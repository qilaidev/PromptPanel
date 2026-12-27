# Workspace UI Specification

## Purpose

The Mac and Android interfaces let users find a saved entry, identify why it matched and open its full text without losing their current work. The local previews use sample data.

## Requirements

### Requirement: Search context

The result list SHALL show why a result matched without changing saved or copied text.

#### Scenario: A term occurs beyond the first line

- **WHEN** a search matches a later line of a long entry
- **THEN** the row shows a bounded excerpt near the match even in compact mode
- **AND** clearing the query restores the selected density.

#### Scenario: A different query has no matches within the selected filters

- **WHEN** the user edits a query while a type or tag is selected
- **THEN** the selected filters stay visible even at zero results
- **AND** clearing those filters can recover results without retyping the query.

### Requirement: Local appearance

The application SHALL keep color palette separate from appearance and density.

#### Scenario: Switching between light and dark

- **WHEN** the system appearance or selected theme changes
- **THEN** the selected palette is retained with legible foregrounds
- **AND** missing or unknown palette preferences use monochrome.

### Requirement: Mobile navigation

The mobile library SHALL preserve the current context when users inspect results and filters.

#### Scenario: Combined filters and nested sheets

- **WHEN** a user combines a type with a tag
- **THEN** each count reflects the other active condition
- **AND** closing a child sheet returns control to the parent
- **AND** dismissing a search preserves the original filters and quick draft.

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
