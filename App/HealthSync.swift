import DashKit
import Foundation
import HealthKit
import Observation

/// Reads Apple Health on this iPhone and sends the server what it does not have yet.
///
/// The payload has the shape the server already takes from an export app: metrics as rows of
/// {date, qty} by the minute, heart rate as single readings, nights of sleep, workouts. The server keys
/// rows by (metric, time), so a row that came another way is not written twice.
/// Food is not read: the owner keeps it in another system.
@MainActor
@Observable
final class HealthSync {
    enum Phase: Equatable {
        case off, idle, working
        case done(Date, Int)
        case failed(String)
    }

    static let shared = HealthSync()

    private(set) var phase: Phase = .idle
    private let store = HKHealthStore()
    private var watching = false
    private var lastRun = Date.distantPast

    private static let onKey = "health.on"
    private static let deepKey = "health.deep"

    var available: Bool { HKHealthStore.isHealthDataAvailable() }

    /// The owner turned the reading on, on this iPhone.
    var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.onKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.onKey) }
    }

    private init() {
        if !enabled || !available { phase = .off }
    }

    // MARK: Turning on, and waking in the background

    /// Asks iOS for the permission to read (iOS shows its own sheet once), then sends.
    func connect(api: API?) async {
        guard available else { phase = .off; return }
        do {
            try await store.requestAuthorization(toShare: [], read: HealthReader.readTypes)
            enabled = true
            phase = .idle
            watch(api: api)
            await sync(api: api, force: true)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func disconnect() {
        enabled = false
        phase = .off
        store.disableAllBackgroundDelivery { _, _ in }
    }

    /// Lets iOS wake the app when new readings arrive, so the server stays fresh without opening the app.
    /// iOS decides how often; while the iPhone is locked Health cannot be read, and that turn is skipped.
    func watch(api: API?) {
        guard enabled, available, !watching, api != nil else { return }
        watching = true
        let types: [HKSampleType] = [
            HKQuantityType(.heartRateVariabilitySDNN), HKQuantityType(.restingHeartRate), HKQuantityType(.stepCount),
            HKQuantityType(.bodyMass), HKCategoryType(.sleepAnalysis), HKObjectType.workoutType(),
        ]
        for type in types {
            store.enableBackgroundDelivery(for: type, frequency: .hourly) { _, _ in }
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, done, error in
                guard error == nil else { done(); return }
                Task { @MainActor in
                    await HealthSync.shared.sync(api: api, force: false)
                    done()
                }
            }
            store.execute(query)
        }
    }

    // MARK: Sending

    /// `force` skips the pause between runs (a pull to refresh, the button in the settings).
    func sync(api: API?, force: Bool) async {
        guard enabled, available, let api, phase != .working else { return }
        guard force || Date().timeIntervalSince(lastRun) > 600 else { return }
        phase = .working
        lastRun = Date()
        do {
            let state = try await api.call("GET", "/api/health/sync")
            let now = Date()
            // Once a day look far back: readings of the watch can reach the iPhone hours late.
            let today = Day.string(now)
            let deep = UserDefaults.standard.string(forKey: Self.deepKey) != today
            let overlap: TimeInterval = deep ? 36 * 3600 : 3 * 3600
            let floor = now.addingTimeInterval(-14 * 86400)
            func start(_ name: String) -> Date {
                guard let text = state["last"][name].string, let last = HealthReader.iso(text) else { return floor }
                return max(last.addingTimeInterval(-overlap), floor)
            }

            var groups: [[String: Any]] = []
            for metric in HealthReader.metrics {
                let rows = try await HealthReader.minutes(metric, from: start(metric.name), to: now, store: store)
                if !rows.isEmpty { groups.append(["name": metric.name, "units": metric.units, "data": rows]) }
            }
            let beats = try await HealthReader.heartRate(from: start("heart_rate"), to: now, store: store)
            if !beats.isEmpty { groups.append(["name": "heart_rate", "units": "count/min", "data": beats]) }
            let nights = try await HealthReader.nights(after: state["sleepLast"].string, mine: state["sleepLastSource"].string == HealthReader.sourceName, floor: floor, to: now, store: store)
            if !nights.isEmpty { groups.append(["name": "sleep_analysis", "units": "hr", "data": nights]) }
            let workoutsFrom = (state["workoutLast"].string.flatMap(HealthReader.iso) ?? floor).addingTimeInterval(-overlap)
            let workouts = try await HealthReader.workouts(from: max(workoutsFrom, floor), to: now, store: store)

            var inserted = 0
            var first = true
            for batch in Self.batches(groups, limit: 6000) {
                let answer = try await api.send("POST", "/api/health/sync", body: ["data": ["metrics": batch, "workouts": first ? workouts : []]])
                inserted += answer["inserted"].int ?? 0
                first = false
            }
            if first, !workouts.isEmpty {
                try await api.send("POST", "/api/health/sync", body: ["data": ["metrics": [], "workouts": workouts]])
            }
            if deep { UserDefaults.standard.set(today, forKey: Self.deepKey) }
            phase = .done(Date(), inserted)
        } catch {
            phase = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// Splits the rows so that one request carries at most `limit` of them.
    private static func batches(_ groups: [[String: Any]], limit: Int) -> [[[String: Any]]] {
        var out: [[[String: Any]]] = []
        var current: [[String: Any]] = []
        var room = limit
        for group in groups {
            var rows = group["data"] as? [[String: Any]] ?? []
            while !rows.isEmpty {
                let take = Array(rows.prefix(room))
                rows.removeFirst(take.count)
                var part = group
                part["data"] = take
                current.append(part)
                room -= take.count
                if room == 0 {
                    out.append(current)
                    current = []
                    room = limit
                }
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}

/// What is read from Apple Health, and how it is turned into rows for the server.
enum HealthReader {
    struct Metric {
        let name: String
        let units: String
        let id: HKQuantityTypeIdentifier
        let unit: HKUnit
        /// A sum by the minute, or an average of the minute.
        let sum: Bool
        var scale = 1.0
    }

    static let perMinute = HKUnit.count().unitDivided(by: .minute())

    static let metrics: [Metric] = [
        Metric(name: "step_count", units: "count", id: .stepCount, unit: .count(), sum: true),
        Metric(name: "active_energy", units: "kcal", id: .activeEnergyBurned, unit: .kilocalorie(), sum: true),
        Metric(name: "basal_energy_burned", units: "kcal", id: .basalEnergyBurned, unit: .kilocalorie(), sum: true),
        Metric(name: "walking_running_distance", units: "km", id: .distanceWalkingRunning, unit: .meterUnit(with: .kilo), sum: true),
        Metric(name: "apple_exercise_time", units: "min", id: .appleExerciseTime, unit: .minute(), sum: true),
        Metric(name: "apple_stand_time", units: "min", id: .appleStandTime, unit: .minute(), sum: true),
        Metric(name: "flights_climbed", units: "count", id: .flightsClimbed, unit: .count(), sum: true),
        Metric(name: "time_in_daylight", units: "min", id: .timeInDaylight, unit: .minute(), sum: true),
        Metric(name: "heart_rate_variability", units: "ms", id: .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), sum: false),
        Metric(name: "resting_heart_rate", units: "count/min", id: .restingHeartRate, unit: perMinute, sum: false),
        Metric(name: "walking_heart_rate_average", units: "count/min", id: .walkingHeartRateAverage, unit: perMinute, sum: false),
        Metric(name: "respiratory_rate", units: "count/min", id: .respiratoryRate, unit: perMinute, sum: false),
        Metric(name: "blood_oxygen_saturation", units: "%", id: .oxygenSaturation, unit: .percent(), sum: false, scale: 100),
        Metric(name: "apple_sleeping_wrist_temperature", units: "degC", id: .appleSleepingWristTemperature, unit: .degreeCelsius(), sum: false),
        Metric(name: "weight_body_mass", units: "kg", id: .bodyMass, unit: .gramUnit(with: .kilo), sum: false),
        Metric(name: "body_fat_percentage", units: "%", id: .bodyFatPercentage, unit: .percent(), sum: false, scale: 100),
        Metric(name: "lean_body_mass", units: "kg", id: .leanBodyMass, unit: .gramUnit(with: .kilo), sum: false),
        Metric(name: "body_mass_index", units: "count", id: .bodyMassIndex, unit: .count(), sum: false),
    ]

    static var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = [HKQuantityType(.heartRate), HKCategoryType(.sleepAnalysis), HKObjectType.workoutType()]
        for metric in metrics { types.insert(HKQuantityType(metric.id)) }
        return types
    }

    // MARK: Reading

    static let sourceName = "Mano diena"

    static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return f
    }()

    static func iso(_ text: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = f.date(from: text) { return date }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: text)
    }

    /// One row a minute that has readings: the sum of the minute, or its average.
    static func minutes(_ metric: Metric, from: Date, to: Date, store: HKHealthStore) async throws -> [[String: Any]] {
        let calendar = Calendar.current
        let anchor = calendar.startOfDay(for: from)
        let begin = calendar.dateInterval(of: .minute, for: from)?.start ?? from
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(metric.id), predicate: HKQuery.predicateForSamples(withStart: begin, end: to)),
            options: metric.sum ? .cumulativeSum : .discreteAverage,
            anchorDate: anchor,
            intervalComponents: DateComponents(minute: 1))
        let collection: HKStatisticsCollection
        do {
            collection = try await descriptor.result(for: store)
        } catch let error as HKError where error.code == .errorNoData || error.code == .errorAuthorizationNotDetermined {
            return []
        }
        var rows: [[String: Any]] = []
        for item in collection.statistics() {
            guard item.startDate >= begin, let quantity = metric.sum ? item.sumQuantity() : item.averageQuantity() else { continue }
            let value = quantity.doubleValue(for: metric.unit) * metric.scale
            guard value.isFinite, !(metric.sum && value <= 0) else { continue }
            rows.append(["date": stamp.string(from: item.startDate), "qty": value])
        }
        return rows
    }

    /// Every reading of the pulse by itself, to the second.
    static func heartRate(from: Date, to: Date, store: HKHealthStore) async throws -> [[String: Any]] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForSamples(withStart: from, end: to))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        let samples = try await descriptor.result(for: store)
        var seen = Set<String>()
        var rows: [[String: Any]] = []
        for sample in samples {
            let date = stamp.string(from: sample.startDate)
            guard seen.insert(date).inserted else { continue }
            let value = sample.quantity.doubleValue(for: perMinute)
            rows.append(["date": date, "Min": value, "Avg": value, "Max": value])
        }
        return rows
    }

    /// Nights the server lacks. The last night it has is sent again only when this app wrote it,
    /// so that a night written another way is never replaced.
    static func nights(after last: String?, mine: Bool, floor: Date, to: Date, store: HKHealthStore) async throws -> [[String: Any]] {
        let calendar = Calendar.current
        let from = last.flatMap { Day.date($0) }.map { $0.addingTimeInterval(-86400) } ?? floor
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: HKQuery.predicateForSamples(withStart: from, end: to))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        let samples = try await descriptor.result(for: store)

        // A night belongs to the day it ends on; an evening after 18:00 already belongs to the next day.
        var byDay: [String: [HKCategorySample]] = [:]
        for sample in samples {
            let day = Day.string(sample.endDate.addingTimeInterval(6 * 3600))
            byDay[day, default: []].append(sample)
        }
        var rows: [[String: Any]] = []
        for (day, list) in byDay.sorted(by: { $0.key < $1.key }) {
            if let last, day < last || (day == last && !mine) { continue }
            let staged = list.filter { [.asleepCore, .asleepDeep, .asleepREM].contains(HKCategoryValueSleepAnalysis(rawValue: $0.value)) }
            // With stages (a watch) the plain "asleep" of another source would count the night twice.
            let asleep = staged.isEmpty ? list.filter { HKCategoryValueSleepAnalysis(rawValue: $0.value) == .asleepUnspecified } : staged
            guard !asleep.isEmpty else { continue }
            // The longest run of sleep without a gap of two hours: a nap in the day is left out.
            var blocks: [[HKCategorySample]] = []
            for sample in asleep {
                if let end = blocks.last?.map(\.endDate).max(), sample.startDate.timeIntervalSince(end) < 2 * 3600 {
                    blocks[blocks.count - 1].append(sample)
                } else {
                    blocks.append([sample])
                }
            }
            func hours(_ items: [HKCategorySample]) -> Double { items.reduce(0) { $0 + $1.endDate.timeIntervalSince($1.startDate) } / 3600 }
            guard let block = blocks.max(by: { hours($0) < hours($1) }), let begin = block.map(\.startDate).min(), let end = block.map(\.endDate).max() else { continue }
            let total = hours(block)
            guard total >= 1 else { continue }
            func stage(_ value: HKCategoryValueSleepAnalysis) -> Double { hours(block.filter { $0.value == value.rawValue }) }
            let awake = hours(list.filter { $0.value == HKCategoryValueSleepAnalysis.awake.rawValue && $0.startDate >= begin && $0.endDate <= end })
            let inBed = list.filter { $0.value == HKCategoryValueSleepAnalysis.inBed.rawValue && $0.endDate > begin && $0.startDate < end }
            guard let midnight = Day.date(day).map({ calendar.startOfDay(for: $0) }) else { continue }
            var row: [String: Any] = [
                "date": stamp.string(from: midnight),
                "sleepStart": stamp.string(from: begin),
                "sleepEnd": stamp.string(from: end),
                "totalSleep": total,
                "awake": awake,
                "source": sourceName,
            ]
            if staged.isEmpty {
                row["asleep"] = total
            } else {
                row["core"] = stage(.asleepCore)
                row["deep"] = stage(.asleepDeep)
                row["rem"] = stage(.asleepREM)
            }
            if let bedStart = inBed.map(\.startDate).min(), let bedEnd = inBed.map(\.endDate).max() {
                row["inBedStart"] = stamp.string(from: bedStart)
                row["inBedEnd"] = stamp.string(from: bedEnd)
                row["inBed"] = hours(inBed)
            }
            rows.append(row)
        }
        return rows
    }

    static func workouts(from: Date, to: Date, store: HKHealthStore) async throws -> [[String: Any]] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: from, end: to))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        let found = try await descriptor.result(for: store)
        var rows: [[String: Any]] = []
        for workout in found where workout.endDate <= to {
            var row: [String: Any] = [
                "name": workoutName(workout.workoutActivityType),
                "start": stamp.string(from: workout.startDate),
                "end": stamp.string(from: workout.endDate),
                "duration": workout.duration,
                "source": ["name": workout.sourceRevision.source.name, "identifier": workout.sourceRevision.source.bundleIdentifier],
            ]
            if let energy = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()) {
                row["activeEnergyBurned"] = ["qty": energy, "units": "kcal"]
                row["totalEnergy"] = ["qty": energy, "units": "kcal"]
            }
            let distances: [HKQuantityTypeIdentifier] = [.distanceWalkingRunning, .distanceCycling, .distanceDownhillSnowSports, .distanceSwimming]
            if let km = distances.compactMap({ workout.statistics(for: HKQuantityType($0))?.sumQuantity()?.doubleValue(for: .meterUnit(with: .kilo)) }).max(), km > 0 {
                row["distance"] = ["qty": km, "units": "km"]
            }
            let pulse = HKStatisticsQueryDescriptor(
                predicate: .quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate)),
                options: [.discreteAverage, .discreteMax])
            if let stats = try? await pulse.result(for: store) {
                if let average = stats.averageQuantity()?.doubleValue(for: perMinute) { row["avgHeartRate"] = ["qty": average, "units": "bpm"] }
                if let top = stats.maximumQuantity()?.doubleValue(for: perMinute) { row["maxHeartRate"] = ["qty": top, "units": "bpm"] }
            }
            rows.append(row)
        }
        return rows
    }

    /// The names the server already has for workouts: the words of the type, each with a capital.
    static func workoutName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .walking: "Walking"
        case .running: "Running"
        case .cycling: "Cycling"
        case .hiking: "Hiking"
        case .swimming: "Swimming"
        case .yoga: "Yoga"
        case .pilates: "Pilates"
        case .rowing: "Rowing"
        case .elliptical: "Elliptical"
        case .tennis: "Tennis"
        case .golf: "Golf"
        case .snowboarding: "Snowboarding"
        case .downhillSkiing: "Downhill Skiing"
        case .crossCountrySkiing: "Cross Country Skiing"
        case .crossTraining: "Cross Training"
        case .coreTraining: "Core Training"
        case .mixedCardio: "Mixed Cardio"
        case .stairClimbing: "Stair Climbing"
        case .traditionalStrengthTraining: "Traditional Strength Training"
        case .functionalStrengthTraining: "Functional Strength Training"
        case .highIntensityIntervalTraining: "High Intensity Interval Training"
        case .flexibility: "Flexibility"
        case .cooldown: "Cooldown"
        case .mindAndBody: "Mind and Body"
        case .dance, .cardioDance, .socialDance: "Dance"
        case .skatingSports: "Skating Sports"
        case .paddleSports: "Paddle Sports"
        case .waterFitness: "Water Fitness"
        case .other: "Other"
        default: "Other"
        }
    }
}
