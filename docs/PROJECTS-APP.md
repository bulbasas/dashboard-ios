# Projects and the board in the app

Everything the app asks and how the answers are read is in `DashKit/Sources/DashKit/ProjectsAPI.swift`; the columns, the moves and the filter are in `Board.swift`. Both are tested without an iPhone.

## Which server can what

| | Server with the projects contract | Older server |
|---|---|---|
| Board | `GET /api/tasks/board` | the lists `view=all` and `view=archive`, put into columns on the phone |
| Move | `POST /api/tasks/:id/move` with `from` and `updated_at` | `PATCH /api/tasks/:id`: a change made elsewhere is not noticed |
| Link many | `POST /api/tasks/link`, one undo | one `PATCH` per task, the undo takes them back one by one |
| Columns of the Claude queue | all seven | without ideas and analysis, unless the overview counts them |
| Kind and aliases of a project | shown and changed | hidden, never sent |
| Tasks of Claude without a link | in no project | named after their folder, only for the filter |

The app tries the new address first. "No such address" (404 without a code, 405) or a refused word in a question (400 `validation`) means an older server. Nothing has been written at that point, so the older way is safe to take.
Without the queue of Claude or without projects the screen says that the server has to be updated.

## Moves

A card stands in the new column at once. When the server says no, it goes back, the reason is shown and the lists come anew. On `stale` the card of `details.item` is shown where it really is; the app does not repeat the move. While the server has not answered, the card does not move again. The next move starts from the task the server gave back, not from the list. A question or a dialog keeps the card it was opened with, so a change made meanwhile is met as `stale` and shown before anything is written over it.
"Laukiama" asks what is waited for, "Atlikta" asks for the result, which may stay empty. Over the limit of tasks being done, the app asks which other one to put back.

## Not there yet

Asked of the server:
- `limit_focus` is missing in the error table of the contract. A closed task that was a main one of today can meet it when it is reopened, and `move` takes no `focus`. The app then sends `PATCH` with `focus: false` and `expect`, so a stale card is still noticed.
- `POST /api/tasks/projects` over the limit of active goals cannot take a `pause_id`; the app only says so and the project can begin as a plan.
- The board of the own tasks shows the closed ones of 14 days, a board of one project all of them: the column says only that there are more.

- `POST /api/tasks/projects` has no key against repeating. The app writes down what it sends before it sends it. After a lost answer, also after a restart, it reads the list of projects: a new one with the same title is shown and nothing is sent; without one the person is told and may save again. The app never repeats the request by itself.
- Nothing says what the server can do. The app asks for the board once and learns it from the answer; a field in the overview would be plainer.

Left out of the app for now: moves without a connection, choosing tasks while a project is being created (`task_ids`).

## Pictures of the screens

`.github/workflows/shots.yml` opens the app in the simulator with `-demo YES -demo.screen board` and the like (`scripts/ci-shots.sh`), then taps through the same screens (`UITests/ShotsTests.swift`). `App/Demo.swift` answers instead of a server, with made-up data and without the network. All of it is inside `#if DEBUG`; `ios.yml` checks that the Release build has none of it.
