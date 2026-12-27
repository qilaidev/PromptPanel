## ADDED Requirements

### Requirement: Consistent selection during background work

The Mac library and panel SHALL keep results, shortcuts and history associated with the current query and entry.

#### Scenario: A request is superseded

- **WHEN** a newer query or quick capture replaces a pending search
- **THEN** old work cannot replace the active result or execute a deferred shortcut.

#### Scenario: Switching entries while loading history

- **WHEN** the selected entry changes before its history arrives
- **THEN** history belonging to the previous entry is unavailable for display or restore.

#### Scenario: An edit blocks an incoming search result

- **WHEN** an unfinished edit prevents switching away from a row that a pending query would remove
- **THEN** the current selection and draft stay together until the edit is saved or reverted
- **AND** the library runs the current query again.

#### Scenario: Narrowing a large library

- **WHEN** a user refines a query, edits an entry or changes a filter
- **THEN** matching rows reflect current data, preserve each client's tag rules and stable ordering, and keep the full text available for copying.
