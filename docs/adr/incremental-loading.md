# Architecture decision: incremental loading with a watermark, an overlap window and newest-version-wins

- **Status:** Accepted and implemented
- **First written:** 29 October 2026 · **Last reviewed against the code:** 14 December 2026

## Context

The pipeline loads two San Francisco datasets from the DataSF portal every day:

| Dataset | Rows (November 2026) | Unique key | Daily growth |
|---|---|---|---|
| Fire/EMS calls for service | about 7.5 million | `rowid` (0 duplicates, measured) | about 1,100 rows |
| Police calls for service (closed) | about 8.0 million | `cad_number` (0 duplicates, measured) | about 2,200 rows |

Each daily load must pick up new rows and older rows that the portal reloads or corrects, without duplicates and without reloading the full history.

What was measured before deciding:

- `data_loaded_at` changes when the portal reloads or corrects an older row (2,174 older fire/EMS rows were reloaded in one month). `data_as_of` does not change on reloads.
- Whole batches share one `data_loaded_at` value: millions of rows were stamped with a single value during bulk reloads.
- The portal loads once a day, around 04:05 (fire/EMS) and 05:14 (police) San Francisco local time.
- `data_loaded_at` is San Francisco local time without a time-zone marker: for the same load, the portal's UTC update time minus the newest `data_loaded_at` was +8.01 hours.
- Filtering on `data_loaded_at`, ordered by `data_loaded_at` and the key, pages completely: server count equal to rows received, 0 duplicate keys.

## Decision

1. **Watermark.** Each run requests rows whose `data_loaded_at` is later than the last successful watermark minus an overlap window. The watermark is the newest `data_loaded_at` exactly as the API returned it, in San Francisco local time, passed back unchanged and never computed from a UTC clock.
2. **Overlap window:** 2 days for fire/EMS and police, 7 days for weather (recent weather values are revised). Both are settings in `config/config.yaml`, not in code.
3. **Newest version wins, in Silver.** S3 raw files and the Postgres `bronze` tables keep every version as received. Silver keeps one row per key: the version with the latest `data_loaded_at`, then the latest Bronze load time, then the highest file row. Every table from Silver on is unique, enforced by `unique` and `not_null` tests on the key.
4. **Watermark written last.** The new watermark is saved only after all files of the run and the manifest are written to S3. A failed run repeats from the old watermark.
5. **Stable paging.** Requests are ordered by `data_loaded_at` and the key, so pages do not shift between requests.
6. **Backfill.** A source without a watermark starts with a full historical backfill:
   - month by month on the call date (fire/EMS from January 2000, police from December 2014), plus one query for rows without a call date, so those rows reach quarantine instead of vanishing;
   - progress is saved in S3 per finished month, so an interrupted backfill resumes at the next unfinished month;
   - the watermark is written only after the whole history is loaded;
   - a test mode loads chosen months without writing any state.
7. **Per source.** Each source has its own watermark file in S3 (`state/`, versioned) and runs independently.

```
API ──(each run: watermark − overlap)──► S3 raw/ (one folder per run, every version kept)
                                           │
                                           ▼  loader, per file
                                  Postgres bronze (every version of the current files)
                                           │
                                           ▼  dbt: newest version per key
                                  Silver (one row per rowid / cad_number)
```

Rows read twice through the overlap are absorbed by the newest-version rule, so the overlap never creates duplicates from Silver on.

### Why an overlap window

A strict "newer than the watermark" query can miss rows when:

1. a source batch is still being written while the pipeline reads it; the rest of the batch shares the same timestamp and is never read;
2. a run fails halfway through a large batch that shares one timestamp;
3. a watermark is ever saved too early.

The overlap gives a second chance in all three cases, at a cost of a few thousand re-read rows per run.

### Why 2 days

A safety margin, not a measured value: it covers at least one full missed daily load on either side of a run. Measuring whether the margin is ever needed (counting rows inside the overlap that were not already stored) is planned but not implemented.

## Alternatives considered

| Alternative | Why rejected |
|---|---|
| Watermark on `data_as_of` | Does not change on reloads; corrections would be missed |
| Watermark on the call date | Misses older rows that are reloaded later |
| No overlap | Can miss rows in the three situations above |
| A much larger overlap, for example 30 days | About 30 times more re-reads for no measured benefit |
| Full reload every day | About 15.5 million rows per run; slow and heavy on a public API |
| Append-only without newest-version-wins | Overlaps and reloads would create duplicates or stale versions |
| Watermark converted to UTC | Needs the daylight-saving rule on every run; a mistake would shift the window by 7–8 hours without a visible error |
| Merging in Bronze instead of Silver | Bronze would no longer be a faithful copy of what arrived |

## Consequences

**Positive**
- Daily runs are small: a few thousand rows.
- Reloads and corrections inside the overlap are picked up automatically.
- Runs are idempotent: repeats and overlaps never create duplicates from Silver on.
- Every version is kept (S3 and Bronze), so Silver can always be rebuilt and earlier versions inspected.
- The same logic serves daily loads, retries and the backfill.

**Negative and risks**
- Depends on the portal maintaining `data_loaded_at`. A correction that does not move it, or arrives later than the overlap, is not fetched.
- Rows deleted at the source are not detected.
- Each run re-reads the overlap; Bronze grows by those rows.
- The watermark is in San Francisco local time while the rest of the platform uses UTC; a documented exception.
- When the same S3 file is loaded again with new content, the loader replaces that file's rows in Postgres `bronze`; earlier versions of the file remain only in S3 (versioning enabled). Any incremental model built on Postgres `bronze` must treat a reloaded file as a possible deletion.

## Review notes (14 December 2026)

- The first version described loading Bronze into Snowflake. The platform now loads S3 files into a local Postgres `bronze` schema; the decision itself is unchanged.
- Police backfill starts in December 2014 in the config, so calls from the last days of 2014 are fetched; Silver keeps calls from 1 January 2015.
- The overlap measurement is still open (see "Why 2 days").
