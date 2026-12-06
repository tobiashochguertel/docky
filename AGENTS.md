<!-- BEGIN: project-todos agent instructions -->
## Project Todos Management

This repository tracks tasks, follow-ups, and planned work in `project-todos.yaml` backed by JSON Schema Draft 2020-12.

### Guidelines for AI Agents

1. **Discovery & Alignment**: Always inspect `project-todos.yaml` at repository root when planning work, discovering
   debt, or finishing a task.
2. **Adding New Todos**:
   - Write **what** is needed and the expected outcome, not implementation internals or code analysis.
   - Follow the schema (required fields: `id`, `title`, `description`, `status`, `priority`, `tags`, `created`).
   - Use kebab-case for `id` (e.g., `fix-auth-token-refresh`).
   - Set `created` timestamps with current ISO date, time, and timezone offset.
3. **Updating Todos**:
   - Update `status` to `in-progress` when actively working on a todo.
   - Mark `status` as `done` when the task and its tests are verified.
   - You can also use the CLI: `project-todos-cli done <todo-id>` or `project-todos-cli set status <todo-id> <status>`.
4. **Validation**:
   - Always run validation before committing changes to `project-todos.yaml`:

     ```bash
     project-todos-cli validate
     ```

     *(Or via uv: `uv run --project /path/to/project-todos-cli project-todos-cli validate`)*
<!-- END: project-todos agent instructions -->

## Kanban Board

This repository uses `kanban.yaml` as a Kanban overlay on `project-todos.yaml`.
The board columns are `backlog`, `next`, `in-progress`, `review`, and `done`.

### Guidelines for AI Agents

1. Inspect the board with `project-todos-cli kanban board` before choosing work.
2. Pull work in board order and respect WIP limits (`next`: 4, `in-progress`: 1, `review`: 2).
3. Use CLI commands such as `project-todos-cli kanban move <todo-id> <column>` rather than hand-editing `kanban.yaml`.
4. Keep todo statuses synchronized with column placement; use `project-todos-cli kanban sync` if they drift.
5. Run `project-todos-cli kanban validate` before committing tracker or board changes.

## Upstream Sync Policy

Upstream (`josejuanqm/docky`) is integrated into `main` **only with a real git merge**:

```bash
git switch -c integrate/upstream-YYYY-MM-DD main
git merge --no-ff upstream/main
```

- **Never** use `git merge -s ours` to "record" upstream commits. That makes upstream
  an ancestor while discarding its content, so `git log main..upstream/main` looks clean
  but no real upstream change exists in the fork.
- **Never** replace a merge with cherry-picks onto a synthetic branch. The resulting commits
  have new hashes, so the project cannot be audited commit by commit against upstream.
- Resolve conflicts by adopting the upstream behavior and keeping the fork APIs: `DockyLog`
  instrumentation, tile labels and label-aware sizing, layout snapshots and geometry capture,
  context-action `isEnabled`, profile copy semantics, and the XCTest-host early return.
- Verify before merging into `main`:

  ```bash
  git merge-base --is-ancestor upstream/main HEAD && echo "upstream is an ancestor"
  git log --oneline HEAD..upstream/main   # must be empty
  mise run docky:test
  mise run docky:build
  ```

- Then fast-forward `main` to the verified merge commit and push.
- The 2026-12-05 cherry-pick integration is preserved as tags, not branches:
  `archive/lane/*` (one tag per lane), `archive/2026-12-05-main-before-cleanup`, and
  `archive/2026-12-05-cherrypick-merge`. The temporary lane branches were removed after
  the merge was verified. The only branches kept are the unintegrated lines
  `pr-134-head` and `feat/mas-sandbox`.

## Build & Test Notes (learned)

- **Always run tests via `mise run docky:test`** — it re-signs the test bundle first. Running
  `xcodebuild test-without-building` directly after `mise run docky:build` hangs the test runner
  because `docky:build` re-signs without `get-task-allow`.
- Debug launches write logs to `~/Library/Logs/Docky/docky-debug.log` (enable with
  `docky.py debug --enable --log-level trace`). A fresh signed build opened directly may show a
  "Move to Applications?" prompt — dismiss it or launch with the deferred-path defaults key.
- Agent validation notes land in `docs-validation-notes.md` at the worktree root; fold them into
  `docs/upstream-analysis/` when merging the branch.
