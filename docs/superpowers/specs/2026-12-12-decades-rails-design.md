# Decades rails on Home (#169)

## Intent

More variety on Home. Alongside the genre, studio, actor and director rails,
Home gets rails such as "90s Movies" and "00s Shows": a random selection of
titles from one decade, at a random place among the other random rails,
below Recently Added. Both apps (the Apple TV shares `HomeViewModel`).

## Goals, non-goals

- Goal: a decade rail per decade the library actually holds, for movies and
  for shows, competing on equal terms with the other dynamic rails.
- Non-goal: weighting older or newer decades (Benjamin, 2026-12-12: the
  point is variety, so equal weighting).
- Non-goal: changing how the other rails are chosen, batched or sorted.
- Anti-goal: a decade rail with a handful of titles, or requests wasted on
  decades the library doesn't have.

## Approaches

1. **New `DynamicRailCandidate.decade(kind:startYear:)`, discovered through
   `/Years`** (chosen). One call per kind, like `/Genres`, grouped into
   decades; joins the existing shuffled pool, so placement, batching, the
   5-title minimum and the random sort come for free.
2. A fixed list of decades (1920s to now) as candidates. No discovery call,
   but every empty decade costs a fetch in a batch of five and delays real
   rails.
3. A separate decades section on Home. Doesn't meet "placed randomly like
   the other random rails".

## Design

- **Discovery**: `JellyfinAPIClient.years(userID:includeItemTypes:)` calls
  `GET /Years` (recursive, scoped by `IncludeItemTypes`), beside `genres`
  and `studios`. Each returned year (from its `Name`, or `ProductionYear`)
  is rounded down to its decade; the distinct decades become candidates.
  Best-effort like the other five discovery calls: a failure sets
  `dynamicRailCandidatesFailed` and leaves the rest standing.
- **Items**: `client.items(... years: [1990...1999] ...)`, a new `years:`
  parameter sent as Jellyfin's comma-delimited `Years`, with the same
  Random-then-SortName fetch and 16-item cap as the other candidates.
- **Which decade a title is in**: its `ProductionYear`; a show's is its
  premiere year. That is how `MediaItem.decade` and the grid's Decade filter
  already work.
- **Titles** (Benjamin, 2026-12-12): two digits from the 1930s through the
  2020s ("90s Movies", "00s Shows", "20s Shows"), four digits before 1930
  ("1920s Movies"), so the 1920s and the 2020s never share a name. Same
  unlocalized interpolation as the other `railTitle`s.
- **See All**: the Movies or Shows grid with the decade preset, through a
  new `CollectionQuery.initialDecade` seeding
  `CollectionGridViewModel.selectedDecade`, as `initialGenre` does.
- **Stub server**: answers `/Years` from the fixture library's years, `[]`
  under `thinDynamicRails` (whose journey expects one rail), and filters
  `/Items` by `Years`. The fixture's five 2010s movies make "10s Movies".

## Tests

- `DynamicRailCandidateTests`: titles at the boundaries (1920s, 1930s,
  2000s, 2020s) and the decade See All query.
- `HomeViewModelTests`: `/Years` answers become decade candidates (one per
  decade, per kind), a rail's request carries the decade's ten years, and a
  failed `/Years` doesn't drop the other rails.
- `JellyfinAPIClientTests`: the `/Years` request and the `Years` param.
- A Home journey per platform reaching "10s Movies", and its See All on iOS
  opening the grid with the decade filter set.

## Left to the builder

Exact `/Years` response shape is checked against the local 12.4 server first;
test names; where the decade-grouping helper lives (on the candidate type is
the default).
