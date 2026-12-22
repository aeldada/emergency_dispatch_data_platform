# Data catalog: Fire Department and Emergency Medical Services Dispatched Calls for Service (`nuek-vuh3`)

Snapshot of the source as measured on 2026-11-13.

Labels: **measured** (queried), **documented** (publisher, with link), **not tested**.

## Overview

| Item | Value | Label |
|---|---|---|
| Publisher | San Francisco Fire Department (DataSF portal) | documented (portal metadata) |
| Link | https://data.sfgov.org/d/nuek-vuh3 ; API https://data.sf.gov/resource/nuek-vuh3.json | documented |
| Licence | Open Data Commons Public Domain Dedication and License (http://opendatacommons.org/licenses/pddl/1.0/) | documented (portal metadata) |
| Update frequency | Data change frequency: Daily; publishing frequency: Daily | documented (portal metadata) |
| Rows updated at (portal) | 2026-11-13T12:04:46+00:00 | documented (portal metadata `rowsUpdatedAt`) |
| Row count today | 7,497,229 rows (query 2026-11-13) | measured |
| History start | first `received_dttm` = 2000-04-12T21:00:29.000; last = 2026-11-13T02:55:49.000 | measured |
| Rows in the measured period (2023-01-01 to 2025-12-31, local received time) | 1,095,429 | measured |
| Columns in source metadata | 37 (including 1 system-computed region column) | measured |

## Grain

- **One row = one unit dispatched to one call** (documented: dataset description, "since most calls involve multiple units, there are multiple records for each call").
- **Unique key: `rowid`** = `call_number` + `-` + `unit_id` (documented: column description).
- Duplicate `rowid` in the measured period: **0 keys, 0 extra rows** (measured).
- Call grain: 534,607 rows in the measured period with `unit_sequence_in_call_dispatch = 1`; `call_number` values with more than one such row: 0 (measured); rows in the measured period with no unit sequence: 1 (measured).

## Columns

Null % = share of rows in the measured period (2023-01-01 to 2025-12-31) where the field is empty (measured with `count(column)`).

| # | Name | Type in source | Description (documented, portal metadata) | Null % (measured period) | Example value |
|---|---|---|---|---|---|
| 1 | `call_number` | text | A unique 9-digit number assigned by the 911 Dispatch Center (DEM) to this call. These number are used for both Police and Fire calls. | 0.00 | 230393333 |
| 2 | `unit_id` | text | Unit Identifier. For example E01 for Engine 1 or T01 for Truck 1. | 0.00 | B09 |
| 3 | `incident_number` | text | A unique 8-digit number assigned by DEM to this Fire incident. | 0.00 | 23019161 |
| 4 | `call_type` | text | Type of call the incident falls into. See in metadata section for more information. | 0.00 | Alarms |
| 5 | `call_date` | calendar_date | Date the call is received at the 911 Dispatch Center. Used for reporting purposes. | 0.00 | 2023-02-08T00:00:00.000 |
| 6 | `watch_date` | calendar_date | Watch date when the call is received. Watch date starts at 0800 each morning and ends at 0800 the next day. | 0.00 | 2023-02-08T00:00:00.000 |
| 7 | `received_dttm` | calendar_date | Date and time of call is received at the 911 Dispatch Center. | 0.00 | 2023-02-08T21:57:58.000 |
| 8 | `entry_dttm` | calendar_date | Date and time the 911 operator submits the entry of the initial call information into the CAD system | 0.00 | 2023-02-08T21:59:51.000 |
| 9 | `dispatch_dttm` | calendar_date | Date and time the 911 operator dispatches this unit to the call. | 0.00 | 2023-02-08T21:59:59.000 |
| 10 | `response_dttm` | calendar_date | Date and time this unit acknowledges the dispatch and records that the unit is en route to the location of the call. | 2.62 | 2023-02-08T22:02:05.000 |
| 11 | `on_scene_dttm` | calendar_date | Date and time the unit records arriving to the location of the incident | 21.95 | 2023-02-08T22:06:35.000 |
| 12 | `transport_dttm` | calendar_date | If this unit is an ambulance, date and time the unit begins the transport to the hospital | 76.20 | 2023-03-18T02:32:42.000 |
| 13 | `hospital_dttm` | calendar_date | If this unit is an ambulance, date and time the unit arrives to the hospital. | 76.59 | 2023-03-18T02:44:37.000 |
| 14 | `call_final_disposition` | text | Disposition of the call (Code). For example TH2: Transport to Hospital - Code 2, FIR: Resolved by Fire Department | 0.00 | Fire |
| 15 | `available_dttm` | calendar_date | Date and time this unit is not longer assigned to this call and it is available for another dispatch. | 0.02 | 2023-02-08T22:07:47.000 |
| 16 | `address` | text | Address of intersection or call box point associated with incident (obfuscated address to protect caller privacy) | 0.01 | GALINDO AVE/CHUMASERO DR |
| 17 | `city` | text | City of incident | 0.12 | San Francisco |
| 18 | `zipcode_of_incident` | text | Zip code of incident | 0.08 | 94132 |
| 19 | `battalion` | text | Emergency Response District (There are 10 Fire Emergency Response Districts) | 0.00 | B08 |
| 20 | `station_area` | text | Fire Station First Response Area associated with the address of the incident | 0.00 | 33 |
| 21 | `box` | text | Fire box associated with the address of the incident. A box is the smallest area used to divide the City. Each box is associated with a unique unit dispatch order. The City is divided into more than 2,400 boxes. | 0.00 | 8422 |
| 22 | `original_priority` | text | Initial call priority (Code 2: Non-Emergency or Code 3:Emergency). | 0.59 | 3 |
| 23 | `priority` | text | Call priority once all information has been asssessed (Code 2: Non-Emergency or Code 3:Emergency). | 0.00 | 3 |
| 24 | `final_priority` | text | Final call priority (Code 2: Non-Emergency or Code 3:Emergency). | 0.00 | 3 |
| 25 | `als_unit` | checkbox | Does this unit includes ALS (Advance Life Support) resources? Is there a paramedic in this unit? | 0.00 | false |
| 26 | `call_type_group` | text | Call types are divided into four main groups: Fire, Alarm, Potential Life Threatening and Non Life Threatening. | 1.86 | Alarm |
| 27 | `number_of_alarms` | number | There are five levels of fire alarms (1-5). The number of alarms indicates the number of resources required in an incident. This number is a combination of engines, trucks, rescue squads, chiefs and EMS units. | 0.00 | 1 |
| 28 | `unit_type` | text | Type of unit responding | 0.00 | CHIEF |
| 29 | `unit_sequence_in_call_dispatch` | number | A number that indicates the order this unit was assigned to this call | 0.00 | 3 |
| 30 | `fire_prevention_district` | text | Bureau of Fire Prevention District associated with this address | 0.00 | 8 |
| 31 | `supervisor_district` | text | Supervisor District number | 0.00 | 7 |
| 32 | `neighborhoods_analysis_boundaries` | text | San Francisco Neighborhood associated with the incident address. | 0.00 | Lakeshore |
| 33 | `rowid` | text | Unique identifier used for managing data updates. It is the concatenation of Call Number and Unit ID separated by a dash | 0.00 | 230393333-B09 |
| 34 | `case_location` | point | Latitude and Longitude for the call | 0.00 | POINT (-122.47314 37.713673) |
| 35 | `data_as_of` | calendar_date | Timestamp when the record (row) was last updated in the source system. | 0.00 | 2024-02-05T03:27:52.000 |
| 36 | `data_loaded_at` | calendar_date | time the data was loaded into the Open Data Portal | 0.00 | 2024-02-05T10:56:25.000 |
| 37 | `:@computed_region_ajp5_b2md` | number | This column was automatically created in order to record in what polygon from the dataset 'Analysis Neighborhoods' (ajp5-b2md) the point in column 'case_location' is located.  This enables the creation of region maps (choropleths) in the visualization canvas and data lens. | 0.10 | 16 |

Source format notes: Socrata returns all values as JSON strings; empty fields are omitted and become NULL. Timestamps are Pacific local time without a marker. System columns `:@computed_region_*` are returned only when selected explicitly.

## Codes

Distinct values and row counts in the measured period (2023-01-01 to 2025-12-31) (measured, `$group` queries; ordered by count, then value). `(null)` = empty field.


### `als_unit` (2 distinct values)

| `als_unit` | Rows |
|---|---|
| True | 634,545 |
| False | 460,884 |

### `battalion` (15 distinct values)

| `battalion` | Rows |
|---|---|
| B02 | 226,630 |
| B03 | 198,961 |
| B04 | 120,236 |
| B01 | 108,306 |
| B10 | 85,944 |
| B08 | 83,280 |
| B06 | 72,275 |
| B05 | 71,376 |
| B09 | 70,219 |
| B07 | 58,151 |
| B99 | 38 |
| XXX | 5 |
| B13 | 4 |
| AMB | 3 |
| B100 | 1 |

### `call_final_disposition` (15 distinct values)

| `call_final_disposition` | Rows |
|---|---|
| Code 2 Transport | 428,193 |
| Fire | 282,965 |
| Other | 223,736 |
| Code 3 Transport | 49,219 |
| Unable to Locate | 35,170 |
| Cancelled | 28,306 |
| Medical Examiner | 15,168 |
| Patient Declined Transport | 13,531 |
| No Merit | 11,496 |
| Against Medical Advice | 5,474 |
| SFPD | 941 |
| Gone on Arrival | 785 |
| Duplicate | 269 |
| Multi-casualty Incident | 149 |
| CHP | 27 |

### `call_type` (31 distinct values)

| `call_type` | Rows |
|---|---|
| Medical Incident | 740,676 |
| Alarms | 156,168 |
| Structure Fire / Smoke in Building | 54,575 |
| Traffic Collision | 36,150 |
| Other | 30,917 |
| Citizen Assist / Service Call | 21,403 |
| Outside Fire | 21,030 |
| Gas Leak (Natural and LP Gases) | 8,940 |
| Water Rescue | 6,131 |
| Electrical Hazard | 5,985 |
| Elevator / Escalator Rescue | 3,819 |
| Vehicle Fire | 3,028 |
| Smoke Investigation (Outside) | 2,339 |
| Odor (Strange / Unknown) | 855 |
| Fuel Spill | 732 |
| Train / Rail Incident | 388 |
| Explosion | 262 |
| HazMat | 260 |
| Extrication / Entrapped (Machinery, Vehicle) | 248 |
| Industrial Accidents | 238 |
| Administrative | 237 |
| Watercraft in Distress | 220 |
| Confined Space / Structure Collapse | 199 |
| Mutual Aid / Assist Outside Agency | 189 |
| High Angle Rescue | 182 |
| Train / Rail Fire | 76 |
| Marine Fire | 74 |
| Assist Police | 50 |
| Aircraft Emergency | 32 |
| Suspicious Package | 14 |
| Lightning Strike (Investigation) | 12 |

### `call_type_group` (5 distinct values)

| `call_type_group` | Rows |
|---|---|
| Potentially Life-Threatening | 547,197 |
| Alarm | 250,415 |
| Non Life-threatening | 229,123 |
| Fire | 48,281 |
| (null) | 20,413 |

### `city` (9 distinct values)

| `city` | Rows |
|---|---|
| San Francisco | 1,078,599 |
| Presidio | 6,946 |
| Treasure Isla | 5,906 |
| (null) | 1,323 |
| Yerba Buena | 1,024 |
| Hunters Point | 861 |
| Fort Mason | 663 |
| Daly City | 86 |
| Brisbane | 21 |

### `final_priority` (2 distinct values)

| `final_priority` | Rows |
|---|---|
| 3 | 802,742 |
| 2 | 292,687 |

### `fire_prevention_district` (11 distinct values)

| `fire_prevention_district` | Rows |
|---|---|
| 2 | 259,793 |
| 3 | 166,517 |
| 1 | 108,783 |
| 4 | 105,979 |
| 10 | 84,675 |
| 8 | 75,865 |
| 6 | 75,791 |
| 9 | 73,631 |
| 5 | 72,449 |
| 7 | 65,368 |
| None | 6,578 |

### `neighborhoods_analysis_boundaries` (42 distinct values)

| `neighborhoods_analysis_boundaries` | Rows |
|---|---|
| Tenderloin | 164,825 |
| South of Market | 126,014 |
| Mission | 103,462 |
| Financial District/South Beach | 69,114 |
| Bayview Hunters Point | 56,341 |
| Sunset/Parkside | 39,896 |
| Nob Hill | 39,336 |
| Western Addition | 39,189 |
| Hayes Valley | 29,527 |
| Outer Richmond | 26,113 |
| Castro/Upper Market | 23,734 |
| West of Twin Peaks | 23,042 |
| Marina | 21,841 |
| Mission Bay | 20,915 |
| Bernal Heights | 20,228 |
| Pacific Heights | 19,672 |
| Chinatown | 19,364 |
| Excelsior | 19,299 |
| North Beach | 18,148 |
| Russian Hill | 16,950 |
| Lakeshore | 16,829 |
| Outer Mission | 15,554 |
| Inner Sunset | 15,297 |
| Lone Mountain/USF | 14,761 |
| Haight Ashbury | 13,679 |
| Noe Valley | 12,289 |
| Inner Richmond | 11,947 |
| Potrero Hill | 11,865 |
| Oceanview/Merced/Ingleside | 11,568 |
| Visitacion Valley | 11,270 |
| Japantown | 9,783 |
| Portola | 9,638 |
| Presidio Heights | 8,585 |
| Golden Gate Park | 8,170 |
| Presidio | 7,902 |
| Treasure Island | 5,855 |
| Glen Park | 5,481 |
| Twin Peaks | 4,446 |
| Seacliff | 1,796 |
| Lincoln Park | 898 |
| McLaren Park | 596 |
| None | 210 |

### `number_of_alarms` (4 distinct values)

| `number_of_alarms` | Rows |
|---|---|
| 1 | 1,094,113 |
| 2 | 869 |
| 3 | 275 |
| 4 | 172 |

### `original_priority` (10 distinct values)

| `original_priority` | Rows |
|---|---|
| 3 | 647,594 |
| 2 | 203,749 |
| A | 87,332 |
| E | 63,883 |
| 1 | 31,065 |
| B | 29,417 |
| C | 23,388 |
| (null) | 6,480 |
| I | 2,491 |
| T | 30 |

### `priority` (8 distinct values)

| `priority` | Rows |
|---|---|
| 3 | 762,918 |
| 2 | 251,970 |
| 1 | 40,691 |
| E | 39,147 |
| I | 676 |
| A | 21 |
| B | 5 |
| T | 1 |

### `station_area` (46 distinct values)

| `station_area` | Rows |
|---|---|
| 03 | 151,754 |
| 01 | 106,354 |
| 36 | 79,142 |
| 07 | 50,376 |
| 06 | 38,808 |
| 05 | 33,010 |
| 13 | 32,527 |
| 17 | 31,014 |
| 41 | 27,723 |
| 11 | 25,562 |
| 35 | 25,295 |
| 08 | 25,185 |
| 28 | 24,258 |
| 38 | 22,715 |
| 21 | 22,513 |
| 16 | 21,327 |
| 02 | 21,278 |
| 10 | 21,243 |
| 31 | 19,005 |
| 43 | 18,979 |
| 19 | 18,606 |
| 32 | 17,637 |
| 15 | 17,544 |
| 29 | 16,988 |
| 33 | 16,111 |
| 42 | 15,076 |
| 22 | 14,580 |
| 14 | 14,332 |
| 44 | 14,315 |
| 23 | 14,276 |
| 09 | 13,982 |
| 18 | 13,705 |
| 04 | 12,750 |
| 12 | 12,447 |
| 25 | 12,354 |
| 34 | 12,005 |
| 40 | 10,183 |
| 37 | 8,895 |
| 39 | 8,842 |
| 48 | 7,989 |
| 51 | 7,433 |
| 24 | 7,392 |
| 26 | 6,475 |
| 20 | 3,387 |
| (null) | 52 |
| 94 | 5 |

### `supervisor_district` (12 distinct values)

| `supervisor_district` | Rows |
|---|---|
| 6 | 271,630 |
| 5 | 171,658 |
| 3 | 136,798 |
| 9 | 102,002 |
| 10 | 87,915 |
| 2 | 73,194 |
| 8 | 64,329 |
| 7 | 56,272 |
| 1 | 48,196 |
| 11 | 44,303 |
| 4 | 38,935 |
| None | 197 |

### `unit_type` (12 distinct values)

| `unit_type` | Rows |
|---|---|
| ENGINE | 340,763 |
| MEDIC | 314,241 |
| TRUCK | 108,437 |
| PRIVATE | 85,597 |
| CHIEF | 77,595 |
| CP | 62,584 |
| RESCUE CAPTAIN | 40,233 |
| SUPPORT | 27,882 |
| BLS | 22,979 |
| RESCUE SQUAD | 14,279 |
| INVESTIGATION | 786 |
| AIRPORT | 53 |

## Sources

- Portal metadata: https://data.sf.gov/api/views/nuek-vuh3.json
- Dataset page: https://data.sfgov.org/d/nuek-vuh3
- Data dictionary attachment (portal metadata): `FIR-0002_DataDictionary_fire-calls-for-service.xlsx` (not downloaded; **not tested**)
- Related dataset linked in the description: https://data.sfgov.org/Public-Safety/Fire-Incidents/wr8u-xric/about_data

