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

When a closed task comes back and the main ones of today are full (`limit_focus`), the same move is sent again with `focus: false`, `pause_id` included, and the bar says so. A server that does not name `move_focus` gets a `PATCH` with `focus: false` and `expect` instead.

## What the server says it can do

`features` of `GET /api/tasks/overview`. Without the list the server is older; the board is then still found by asking for it. `client_id` and `pause_id` of a new project and `focus` of a move are sent only when their words are there, and the overview is asked again right before.

## A new project and a lost answer

What is sent lies on the disk before it goes out, and nothing is sent again unless the person saves again.
- With `project_client_id`: the next save sends the very same request. The project is made then, or comes back with `repeated`; what was typed since goes as a `PATCH`. Once the server has named the project, its number lies with the draft and only changes go out, compared with the project as it is. The key stays with the draft until then, also after a refusal: the server checks the other fields before the key. `changed`: the project is shown, to be kept, to be changed or to make another one with a new key. `undone`: the person is told, and the next save has a new key.
- Without it: the list of projects is read first. A new one with the same title is shown and nothing is sent; without one the person is told and may save again.

Over the limit of active goals the app asks which one to put on pause: always for a saved project, for a new one with `project_pause_id`.

## Known

- The board of the own tasks shows the closed ones of 14 days, a board of one project all of them: the column says only that there are more.

Left out of the app for now: moves without a connection, choosing tasks while a project is being created (`task_ids`).

## Pictures of the screens

`.github/workflows/shots.yml`, started only by hand, opens the app in the simulator with `-demo YES -demo.screen board` and the like (`scripts/ci-shots.sh`), then taps through the same screens (`UITests/ShotsTests.swift`). `App/Demo.swift` answers instead of a server, with made-up data and without the network. All of it is inside `#if DEBUG`; `ios.yml` checks that the Release build has none of it.
