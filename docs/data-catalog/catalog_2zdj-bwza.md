# Data catalog: Law Enforcement Dispatched Calls for Service: Closed (`2zdj-bwza`)

Snapshot of the source as measured on 2026-11-13.

Labels: **measured** (queried), **documented** (publisher, with link), **not tested**.

## Overview

| Item | Value | Label |
|---|---|---|
| Publisher | San Francisco Emergency Management (DataSF portal) | documented (portal metadata) |
| Link | https://data.sfgov.org/d/2zdj-bwza ; API https://data.sf.gov/resource/2zdj-bwza.json | documented |
| Licence | Open Data Commons Public Domain Dedication and License (http://opendatacommons.org/licenses/pddl/1.0/) | documented (portal metadata) |
| Update frequency | Data change frequency: Daily; publishing frequency: Daily | documented (portal metadata) |
| Rows updated at (portal) | 2026-11-13T13:20:20+00:00 | documented (portal metadata `rowsUpdatedAt`) |
| Row count today | 8,019,880 rows (query 2026-11-13) | measured |
| History start | first `received_datetime` = 2014-12-31T14:11:57.000; last = 2026-11-12T23:38:27.000 | measured |
| Rows in the measured period (2023-01-01 to 2025-12-31, local received time) | 1,746,670 | measured |
| Columns in source metadata | 36 (including 5 system-computed region columns) | measured |

## Grain

- **One row = one call (CAD number)** (documented: `cad_number` description, "Unique 9-digit number assigned ... to this call").
- **Unique key: `cad_number`** (documented).
- Duplicate `cad_number` in the measured period: **0 keys, 0 extra rows** (measured).
- Linked calls for one incident are separate rows, linked by `dup_cad_number` (documented).

## Columns

Null % = share of rows in the measured period (2023-01-01 to 2025-12-31) where the field is empty (measured with `count(column)`).

| # | Name | Type in source | Description (documented, portal metadata) | Null % (measured period) | Example value |
|---|---|---|---|---|---|
| 1 | `cad_number` | text | Unique 9-digit number assigned by the 911 Dispatch Center (DEM) to this call. Both Police and Fire Depts use these numbers. | 0.00 | 230521493 |
| 2 | `dup_cad_number` | text | If a call is later determined to be related to a single incident that received multiple dispatched calls, this field will be populated with the related CAD number. | 97.71 | 252052431 |
| 3 | `pd_incident_report` | text | If a police incident report is created as a result of this call the report number will be found here. | 90.75 | PD230437837 |
| 4 | `received_datetime` | calendar_date | Date and time when the 911 Dispatch Center receives the call or, when onview_flag = Y, an officer initiates an on-view incident | 0.00 | 2023-02-21T12:20:52.000 |
| 5 | `entry_datetime` | calendar_date | Date and time when the 911 operator submits the initial call information into the CAD system or, when onview_flag = Y, an officer initiates an on-view incident | 0.00 | 2023-02-21T12:20:52.000 |
| 6 | `dispatch_datetime` | calendar_date | Date and time when the 911 operator dispatches the first unit to the location of the incident or, when onview_flag = Y, an officer initiates an on-view incident | 0.00 | 2023-02-21T13:06:15.000 |
| 7 | `enroute_datetime` | calendar_date | Date and time when the first unit acknowledges the dispatch and records that they are enroute to the location of the incident or, when onview_flag = Y, an officer initiates an on-view incident | 0.00 | 2023-02-21T13:06:15.000 |
| 8 | `onscene_datetime` | calendar_date | Date and time the first unit records arriving at the location of the incident or, when onview_flag = Y, an officer initiates an on-view incident | 14.24 | 2023-03-16T10:49:21.000 |
| 9 | `close_datetime` | calendar_date | Date and time when the last unit responding closes the call | 0.00 | 2023-02-21T13:16:01.000 |
| 10 | `call_type_original` | text | Call type code as originally coded/selected by dispatcher | 0.00 | 587 |
| 11 | `call_type_original_desc` | text | Standard description of original call type | 0.00 | TRAF VIOLATION CITE |
| 12 | `call_type_original_notes` | text | Any notes regarding the original call type entered by the dispatcher | 82.46 | RO |
| 13 | `call_type_final` | text | Final call type code as coded/selected by dispatcher. For closed calls this is the last call type code. For open calls this code may continue to change. | 0.00 | 587 |
| 14 | `call_type_final_desc` | text | Standard description of final call type | 0.00 | TRAF VIOLATION CITE |
| 15 | `call_type_final_notes` | text | Any notes regarding the final call type entered by the dispatcher | 71.93 | 500E |
| 16 | `priority_original` | text | Priority level originally coded by dispatcher | 0.00 | C |
| 17 | `priority_final` | text | Final priority level for closed calls and most recent priority level for open calls | 0.00 | C |
| 18 | `agency` | text | Primary agency assigned (Police, Sheriff, or MTA). Multiple units from different agencies may respond, but only one agency will be identified as the primary responder. | 0.00 | Municipal Transportation Agency |
| 19 | `disposition` | text | Disposition of call | 7.93 | CIT |
| 20 | `onview_flag` | text | Indicates whether the associated cad_number originated from a 911 call (onview_flag = N) or from a law enforcement unit viewing an incident in the field (onview_flag = Y). The third value, "HSOC", indicates the case was created via 311, routed to the Healthy Streets Outreach Center and logged in the computer aided dispatch system. | 0.00 | N |
| 21 | `sensitive_call` | checkbox | Indicates whether the call is of a sensitive nature. Location information & call notes are not provided for sensitive calls. | 0.00 | false |
| 22 | `intersection_name` | text | Name of intersection used to anonymize the incident location | 2.66 | CLAY ST \ SCOTT ST |
| 23 | `intersection_id` | text | Unique ID for the intersection_point used to anonymize the incident location | 3.44 | 26819000 |
| 24 | `intersection_point` | point | Geographic point representing the anonymized incident location (nearest intersection) | 3.44 | POINT (-122.439135983 37.79008145) |
| 25 | `supervisor_district` | text | Supervisor District based on anonymized intersection coordinates | 3.49 | 2 |
| 26 | `analysis_neighborhood` | text | Analysis Neighborhoods based on anonymized intersection coordinates | 3.46 | Pacific Heights |
| 27 | `police_district` | text | Police District based on anonymized intersection coordinates | 2.83 | RICHMOND |
| 28 | `data_as_of` | calendar_date | Timestamp when data for this call was last extracted from the source CAD system | 0.00 | 2025-01-06T14:54:52.000 |
| 29 | `data_updated_at` | calendar_date | Timestamp when data for this call was last processed | 0.00 | 2026-09-18T13:42:49.714 |
| 30 | `data_loaded_at` | calendar_date | Timestamp when data for this call was last loaded here (into the open data portal) | 0.00 | 2026-09-18T14:01:21.692 |
| 31 | `source_filename` | text | Name of the file from which this call was extracted | 0.00 | cfs_closed_2023.txt |
| 32 | `:@computed_region_6qbp_sg9q` | number | This column was automatically created in order to record in what polygon from the dataset 'SF Find Neighborhoods' (6qbp-sg9q) the point in column 'intersection_point' is located.  This enables the creation of region maps (choropleths) in the visualization canvas and data lens. | 4.85 | 102 |
| 33 | `:@computed_region_qgnn_b9vv` | number | This column was automatically created in order to record in what polygon from the dataset 'Current Police Districts' (qgnn-b9vv) the point in column 'intersection_point' is located.  This enables the creation of region maps (choropleths) in the visualization canvas and data lens. | 3.50 | 4 |
| 34 | `:@computed_region_26cr_cadq` | number | This column was automatically created in order to record in what polygon from the dataset 'Current Supervisor Districts' (26cr-cadq) the point in column 'intersection_point' is located.  This enables the creation of region maps (choropleths) in the visualization canvas and data lens. | 3.45 | 6 |
| 35 | `:@computed_region_ajp5_b2md` | number | This column was automatically created in order to record in what polygon from the dataset 'Analysis Neighborhoods' (ajp5-b2md) the point in column 'intersection_point' is located.  This enables the creation of region maps (choropleths) in the visualization canvas and data lens. | 3.49 | 30 |
| 36 | `:@computed_region_jwn9_ihcz` | number | This column was automatically created in order to record in what polygon from the dataset 'Neighborhoods' (jwn9-ihcz) the point in column 'intersection_point' is located.  This enables the creation of region maps (choropleths) in the visualization canvas and data lens. | 4.85 | 102 |

Source format notes: Socrata returns all values as JSON strings; empty fields are omitted and become NULL. Timestamps are Pacific local time without a marker. System columns `:@computed_region_*` are returned only when selected explicitly.

## Codes

Distinct values and row counts in the measured period (2023-01-01 to 2025-12-31) (measured, `$group` queries; ordered by count, then value). `(null)` = empty field.


### `agency` (4 distinct values)

| `agency` | Rows |
|---|---|
| Police | 1,334,825 |
| Municipal Transportation Agency | 336,859 |
| HEART | 43,366 |
| Sheriff | 31,620 |

### `analysis_neighborhood` (42 distinct values)

| `analysis_neighborhood` | Rows |
|---|---|
| Mission | 193,097 |
| Tenderloin | 169,938 |
| South of Market | 164,225 |
| Bayview Hunters Point | 142,850 |
| Financial District/South Beach | 105,594 |
| (null) | 60,440 |
| Sunset/Parkside | 55,881 |
| Nob Hill | 51,758 |
| Marina | 48,421 |
| Haight Ashbury | 47,458 |
| Castro/Upper Market | 46,162 |
| Western Addition | 44,147 |
| Outer Richmond | 42,542 |
| Hayes Valley | 42,348 |
| Bernal Heights | 35,588 |
| West of Twin Peaks | 34,756 |
| Excelsior | 33,643 |
| Pacific Heights | 30,019 |
| North Beach | 29,487 |
| Inner Richmond | 27,766 |
| Inner Sunset | 27,196 |
| Chinatown | 26,736 |
| Potrero Hill | 25,369 |
| Portola | 24,568 |
| Russian Hill | 24,506 |
| Noe Valley | 23,928 |
| Lone Mountain/USF | 23,501 |
| Mission Bay | 23,266 |
| Outer Mission | 20,264 |
| Oceanview/Merced/Ingleside | 19,688 |
| Lakeshore | 18,514 |
| Golden Gate Park | 15,642 |
| Presidio Heights | 14,487 |
| Visitacion Valley | 14,332 |
| Twin Peaks | 12,970 |
| Japantown | 8,114 |
| Glen Park | 6,954 |
| Treasure Island | 4,689 |
| Seacliff | 2,423 |
| Lincoln Park | 1,507 |
| McLaren Park | 1,370 |
| Presidio | 526 |

### `call_type_final` (161 distinct code + description combinations)

| `call_type_final` | `call_type_final_desc` | Rows |
|---|---|---|
| 903 | PASSING CALL | 354,011 |
| 587 | TRAF VIOLATION CITE | 266,946 |
| 917 | SUSPICIOUS PERSON | 86,075 |
| 418 | FIGHT NO WEAPON | 85,243 |
| 585 | TRAFFIC STOP | 69,519 |
| 588 | TRAF VIOLATION TOW | 60,810 |
| 601 | TRESPASSER | 60,463 |
| 910 | WELL BEING CHECK | 53,418 |
| 100A | AUDIBLE ALARM | 49,592 |
| 415 | NOISE NUISANCE | 49,368 |
| 905 | MEET W/CITY EMPLOYEE | 37,951 |
| 916 | SUSPICIOUS VEHICLE | 35,250 |
| 915 | HOMELESS COMPLAINT | 32,023 |
| 459 | BURGLARY | 31,457 |
| 240 | ASSAULT / BATTERY | 28,773 |
| 488 | PETTY THEFT | 24,405 |
| 919 | SIT/LIE ENFORCEMENT | 24,326 |
| 650 | THREATS / HARASSMENT | 23,719 |
| 913 | COMPLAINT UNKN | 21,867 |
| 409 | TOW TRUCK | 19,439 |
| 594 | VANDALISM | 18,494 |
| 909 | MEET W/CITIZEN | 16,901 |
| 852 | AUTO BOOST / STRIP | 15,578 |
| 1030 | WANTED VEHICLE / SUB | 15,564 |
| 000 | MISC | 14,814 |
| 800 | MENTALLY DISTURBED | 13,703 |
| 801 | SUICIDE ATTEMPT | 12,361 |
| 586 | TRAFFIC HAZARD | 10,627 |
| 519 | INJURY VEH ACCIDENT | 10,546 |
| 851 | STOLEN VEHICLE | 10,525 |
| 418DV | FIGHT NO WEAPON DV | 9,904 |
| 520 | AIDED CASE | 8,588 |
| 222 | PERSON W/KNIFE | 8,222 |
| 921 | BLOCKED SIDEWALK | 8,183 |
| 416 | CITIZEN STANDBY | 7,020 |
| 221 | PERSON W/GUN | 6,931 |
| 311 | INDECENT EXPOSURE | 6,719 |
| 407 | PRISONER TRANSPORT | 6,709 |
| 240DV | ASSAULT / BATTERY DV | 5,707 |
| 518 | VEH ACCIDENT | 5,221 |
| 1036 | URGENT NOTIFICATION | 4,889 |
| 245 | AGG ASSAULT / ADW | 4,766 |
| 809 | MISSING ADULT | 4,553 |
| 918 | PERSON SCREAMING | 4,412 |
| 100P | PANIC ALARM | 4,307 |
| 211 | ROBBERY | 3,729 |
| ARR | ARREST MADE | 3,726 |
| 602 | PERSON BREAKING IN | 3,703 |
| 487 | GRAND THEFT | 3,569 |
| 603 | PROWLER | 3,545 |
| 216 | SHOTS FIRED | 3,523 |
| 528 | FIRE | 3,399 |
| 212 | STRONGARM ROBBERY | 3,310 |
| 417 | RINGING DOORBELL | 3,231 |
| 470 | FRAUD | 3,101 |
| 106J | Psych escort | 3,089 |
| 807 | MISSING JUVENILE | 2,899 |
| 216S | SHOT SPOTTER | 2,652 |
| 405 | CITIZEN ARREST | 2,631 |
| 518HR | H&R VEH ACCIDENT | 2,521 |
| 908 | MUNI INSPECTION | 2,486 |
| 211S | SILENT HOLDUP ALARM | 2,282 |
| 853 | RECOVER MISSING VEH | 2,255 |
| 423 | CIT/COMM ENGAGEMENT | 2,070 |
| 261 | SEXUAL ASSAULT ADULT | 2,046 |
| 519HR | H&R INJURY ACCIDENT | 1,962 |
| 904 | MEET W/OFFICER | 1,938 |
| 595 | GRAFFITI VANDALISM | 1,937 |
| 100S | SILENT ALARM | 1,846 |
| 152 | DRUNK DRIVER | 1,609 |
| 100V | VEHICLE ALARM | 1,484 |
| 219 | STABBING | 1,463 |
| 400 | DEMO / PROTEST | 1,428 |
| 419 | FIGHT W/WEAPONS | 1,426 |
| 811 | INTOXICATED PERSON | 1,397 |
| 799 | SENILE PERSON | 1,369 |
| 100 | ALARM | 1,285 |
| 646 | STALKING | 1,145 |
| 647B | PROSTITUTE/SOLICITE | 982 |
| 914 | PERSON DOWN | 968 |
| 650DV | THREATS DV | 897 |
| 913M | COMPLAINT UNKN | 853 |
| 1096 | SURVEILLANCE | 810 |
| 217 | SHOOTING | 764 |
| 496 | STOLEN PROPERTY | 750 |
| 207 | KIDNAPPING | 678 |
| 106A | 416 for medication | 666 |
| 806 | JUVE BEYOND CONTROL | 557 |
| 5150 | PSYCH EVAL / HOLD | 516 |
| 529 | EXPLOSION | 513 |
| 420 | JUVENILE DISTURBANCE | 452 |
| 148 | RESISTING ARREST | 422 |
| 531 | EXPLOSIVE FOUND | 404 |
| 594DV | VANDALISM DV | 400 |
| 106T | RO Service | 399 |
| 920 | AGGR SOLICITING | 387 |
| MAR | MARINE | 362 |
| 288 | SEXUAL ASSAULT JUVE | 321 |
| 245DV | AGG ASSAULT / ADW DV | 256 |
| 213 | PURSE SNATCH | 246 |
| 106C | Homecheck | 231 |
| 100M | MUNI ALARM | 227 |
| 602DV | PERSON BREAK IN DV | 213 |
| 222DV | PERSON W/KNIFE DV | 201 |
| 530 | BOMB THREAT | 184 |
| 910DV | WELL BEING CHECK DV | 184 |
| 106M | Civil Processes | 179 |
| 368EA | ELDERLY ABUSE | 175 |
| 912 | PERSON DUMPING | 154 |
| 240CA | ASSAULT / BATTERY CA | 146 |
| 527 | BONFIRE | 144 |
| 221DV | PERSON W/GUN DV | 131 |
| 596 | ABANDONED VEHICLE | 123 |
| 106S | 416 for seclusion | 117 |
| 106F | Money Counts | 115 |
| 802 | DEATH / CORONER | 114 |
| 910CA | WELL BEING CHECK CA | 107 |
| 416DV | CITIZEN STANDBY DV | 102 |
| 200G | 3SI ACTIVATION | 95 |
| 646DV | STALKING DV | 91 |
| 240EA | ASSAULT / BATTERY EA | 83 |
| 532 | SUSPICIOUS MAILING | 80 |
| 106R | 416 for restraints | 78 |
| 421 | YOUTH INTERACT | 77 |
| 419DV | FIGHT W/WEAPONS DV | 70 |
| 800CR | MENTALLY DIST CRIT | 64 |
| 106P | Postings | 52 |
| 819 | ROLLING DRUNK PERSON | 52 |
| 910EA | WELL BEING CHECK EA | 51 |
| 187 | HOMICIDE | 49 |
| 470EA | FRAUD EA | 46 |
| 408 | AMBULANCE | 43 |
| 219DV | STABBING DV | 41 |
| 911 | BROKEN WINDOW | 34 |
| 1025 | EMERGENCY BACKUP | 30 |
| 106E | EOD/EDD K-9 | 25 |
| 805 | TRUANCY | 24 |
| 222CR | PERSON W/KNIFE CRIT | 22 |
| 801CR | SUICIDE ATT CRIT | 22 |
| 903P | CITY LOT CHECK | 22 |
| 106N | Narcotics | 14 |
| 535 | HAZMAT INCIDENT | 13 |
| 106V | Evictions | 12 |
| 200 | SIGNAL 200 / RAT | 11 |
| 1000 | YGC / JAIL BREAK | 10 |
| TP | Traffic Pursuit | 10 |
| 245EA | AGG ASSAULT / ADW EA | 6 |
| 418EA | FIGHT NO WEAPON EA | 6 |
| 587LV | TEST | 6 |
| 650EA | THREATS EA | 6 |
| 106W | Warrants | 5 |
| 106K | Keepers | 3 |
| 245CA | AGG ASSAULT / ADW CA | 3 |
| 487EA | GRAND THEFT EA | 2 |
| 1022 | CANCEL COMPLAINT | 1 |
| 406 | OFFICER NEEDS HELP | 1 |
| 488EA | PETTY THEFT EA | 1 |
| 6C | HOME CHECK | 1 |
| 6P | POSTING ASSIGNMENT | 1 |
| 6T | TRO SERVICE | 1 |
| 801L | SUICIDE ATTEMPT | 1 |

### `call_type_original` (875 distinct code + description combinations)

| `call_type_original` | `call_type_original_desc` | Rows |
|---|---|---|
| 903 | PASSING CALL | 354,824 |
| 587 | TRAF VIOLATION CITE | 267,958 |
| 917 | SUSPICIOUS PERSON | 87,046 |
| 418 | FIGHT NO WEAPON | 86,625 |
| 585 | TRAFFIC STOP | 69,586 |
| 601 | TRESPASSER | 61,519 |
| 588 | TRAF VIOLATION TOW | 60,971 |
| 910 | WELL BEING CHECK | 52,322 |
| 100A | AUDIBLE ALARM | 50,067 |
| 415 | NOISE NUISANCE | 49,986 |
| 916 | SUSPICIOUS VEHICLE | 35,825 |
| 459 | BURGLARY | 31,009 |
| 915 | HOMELESS COMPLAINT | 30,185 |
| 240 | ASSAULT / BATTERY | 28,977 |
| 905 | MEET W/CITY EMPLOYEE | 25,371 |
| 488 | PETTY THEFT | 24,356 |
| 650 | THREATS / HARASSMENT | 24,028 |
| 919 | SIT/LIE ENFORCEMENT | 23,350 |
| 913 | COMPLAINT UNKN | 23,138 |
| 909 | MEET W/CITIZEN | 18,586 |
| 409 | TOW TRUCK | 18,345 |
| 594 | VANDALISM | 17,843 |
| 000 | MISC | 17,452 |
| 852 | AUTO BOOST / STRIP | 15,567 |
| 1030 | WANTED VEHICLE / SUB | 14,035 |
| 800 | MENTALLY DISTURBED | 12,217 |
| 801 | SUICIDE ATTEMPT | 11,612 |
| 586 | TRAFFIC HAZARD | 10,615 |
| 851 | STOLEN VEHICLE | 10,454 |
| 921 | BLOCKED SIDEWALK | 10,216 |
| 519 | INJURY VEH ACCIDENT | 9,960 |
| 418DV | FIGHT NO WEAPON DV | 9,294 |
| 520 | AIDED CASE | 7,918 |
| 222 | PERSON W/KNIFE | 7,535 |
| 416 | CITIZEN STANDBY | 7,180 |
| 311 | INDECENT EXPOSURE | 6,691 |
| 407 | PRISONER TRANSPORT | 6,652 |
| 221 | PERSON W/GUN | 6,339 |
| 518 | VEH ACCIDENT | 5,240 |
| 240DV | ASSAULT / BATTERY DV | 4,812 |
| 918 | PERSON SCREAMING | 4,570 |
| 809 | MISSING ADULT | 4,519 |
| 1036 | URGENT NOTIFICATION | 4,406 |
| 100P | PANIC ALARM | 4,269 |
| 245 | AGG ASSAULT / ADW | 3,892 |
| 602 | PERSON BREAKING IN | 3,686 |
| 216 | SHOTS FIRED | 3,498 |
| 603 | PROWLER | 3,492 |
| 487 | GRAND THEFT | 3,360 |
| 417 | RINGING DOORBELL | 3,350 |
| 212 | STRONGARM ROBBERY | 3,272 |
| 470 | FRAUD | 3,091 |
| 106J | Psych escort | 3,065 |
| 211 | ROBBERY | 2,890 |
| 807 | MISSING JUVENILE | 2,877 |
| ARR | ARREST MADE | 2,844 |
| 216S | SHOT SPOTTER | 2,686 |
| 528 | FIRE | 2,660 |
| 405 | CITIZEN ARREST | 2,553 |
| 908 | MUNI INSPECTION | 2,485 |
| 518HR | H&R VEH ACCIDENT | 2,268 |
| 853 | RECOVER MISSING VEH | 2,200 |
| 211S | SILENT HOLDUP ALARM | 2,167 |
| 423 | CIT/COMM ENGAGEMENT | 2,023 |
| 261 | SEXUAL ASSAULT ADULT | 1,971 |
| MED | MEDICAL AID | 1,971 |
| 100S | SILENT ALARM | 1,911 |
| 595 | GRAFFITI VANDALISM | 1,878 |
| 904 | MEET W/OFFICER | 1,817 |
| 9E1 | CARD ARR E/OR | 1,569 |
| 100V | VEHICLE ALARM | 1,468 |
| 152 | DRUNK DRIVER | 1,424 |
| 100 | ALARM | 1,358 |
| 519HR | H&R INJURY ACCIDENT | 1,358 |
| 811 | INTOXICATED PERSON | 1,330 |
| 400 | DEMO / PROTEST | 1,301 |
| 219 | STABBING | 1,188 |
| 419 | FIGHT W/WEAPONS | 1,175 |
| 646 | STALKING | 1,165 |
| 799 | SENILE PERSON | 1,162 |
| 647B | PROSTITUTE/SOLICITE | 982 |
| 914 | PERSON DOWN | 957 |
| 913M | COMPLAINT UNKN | 927 |
| 7A | ADMIN DETAIL | 856 |
| 1096 | SURVEILLANCE | 808 |
| 650DV | THREATS DV | 794 |
| BOX | FULL BOX | 748 |
| 496 | STOLEN PROPERTY | 734 |
| 25A1C | PSYCH-SCRT | 679 |
| 217 | SHOOTING | 674 |
| 106A | 416 for medication | 670 |
| 67B1 | SM OUTSIDE FIRE | 655 |
| 207 | KIDNAPPING | 648 |
| 806 | JUVE BEYOND CONTROL | 535 |
| 529 | EXPLOSION | 502 |
| XR | CODE 2 AMB | 501 |
| 420 | JUVENILE DISTURBANCE | 482 |
| 920 | AGGR SOLICITING | 403 |
| 53B2 | WELFARE CHECK | 387 |
| 31D2 | UNC ABNORM BREATH | 368 |
| 531 | EXPLOSIVE FOUND | 364 |
| 594DV | VANDALISM DV | 341 |
| VF | VEHICLE FIRE | 317 |
| 148 | RESISTING ARREST | 309 |
| 29D2M | AUTO VS PED | 305 |
| 288 | SEXUAL ASSAULT JUVE | 304 |
| 23E1 | OD ARREST | 300 |
| 9B1A | OBVIOUS DEATH | 298 |
| MAR | MARINE | 298 |
| 25D3 | PSYCH-NOT ALERT | 286 |
| 25D3V | PSY-N/ALERT VIOLENT | 276 |
| 29B1 | MVA+INJURIES | 270 |
| XM | CODE 3 MEDIC | 261 |
| 213 | PURSE SNATCH | 254 |
| 29D2L | MVA MC/BIKE | 250 |
| 106T | RO Service | 234 |
| 25B6 | PSYCH UNK STATUS | 233 |
| 100M | MUNI ALARM | 219 |
| 4B1A | ASSAULT | 210 |
| 53A1 | BLDG LOCK IN/OUT | 198 |
| 530 | BOMB THREAT | 178 |
| 368EA | ELDERLY ABUSE | 177 |
| 912 | PERSON DUMPING | 174 |
| 7I | INVESTIGATION DETAIL | 167 |
| 910DV | WELL BEING CHECK DV | 166 |
| 106C | Homecheck | 153 |
| RC | RESCUE CAPTAIN | 153 |
| 25B6V | UNK STATUS VIOLENT | 149 |
| 32D1 | UNKNOWN PROBLEM | 149 |
| 30D5 | HIGH VELOCITY | 145 |
| 31E1 | UNCONCIOUS | 145 |
| 527 | BONFIRE | 145 |
| B | BATTALLION CHIEF | 144 |
| 26A10 | SICK UNWELL/ILL | 141 |
| 602DV | PERSON BREAK IN DV | 140 |
| 596 | ABANDONED VEHICLE | 136 |
| 26D1 | SICK NOT ALERT | 134 |
| 5150 | PSYCH EVAL / HOLD | 134 |
| 240CA | ASSAULT / BATTERY CA | 129 |
| 245DV | AGG ASSAULT / ADW DV | 129 |
| 53O2 | DOWNED TREE/OBJ | 124 |
| 25A1V | PSYCH-VIOLENT | 120 |
| 26B1 | SICK UNK STATUS | 120 |
| 106S | 416 for seclusion | 116 |
| 31D3 | UNC EFF BREATH | 116 |
| 67B1U | SM OUTSIDE FIRE | 116 |
| 222DV | PERSON W/KNIFE DV | 108 |
| 26A1 | SICK EVAL | 104 |
| E | DISPATCH ENGINE | 103 |
| 106F | Money Counts | 102 |
| 416DV | CITIZEN STANDBY DV | 102 |
| 25B3 | PSYCH-SUICIDAL | 98 |
| 910CA | WELL BEING CHECK CA | 96 |
| 9B1 | OBVIOUS DEATH | 94 |
| 106M | Civil Processes | 92 |
| 30B1 | TRAUMA/INJURY | 91 |
| 9B1E | OBVIOUS DEATH | 91 |
| 200G | 3SI ACTIVATION | 89 |
| 29B5 | MVA UNKNOWN | 88 |
| 26C1 | SICK  ALOC | 83 |
| 34B4 | MVA  AIRBAG | 82 |
| 646DV | STALKING DV | 82 |
| 67B1O | SM OUTSIDE FIRE | 82 |
| ENCOUN | CP ENCOUNTER | 81 |
| 532 | SUSPICIOUS MAILING | 80 |
| 25A1 | PSYCH-STABLE | 78 |
| 421 | YOUTH INTERACT | 78 |
| 9B1C | OBVIOUS DEATH | 77 |
| 25C2C | ALOC NO/UNK HX | 76 |
| 67B1B | SM OUTSIDE FIRE | 76 |
| 106R | 416 for restraints | 74 |
| 240EA | ASSAULT / BATTERY EA | 73 |
| 52C3G | COMMERC BLDG GENERAL | 73 |
| 221DV | PERSON W/GUN DV | 70 |
| 000L | MISC | 69 |
| 7F | ON FOOT | 68 |
| 9E2 | CARD ARR E/OR | 68 |
| 55B2 | WIRE DOWN | 66 |
| 31D4 | FAINTED NOT ALERT | 65 |
| ADM | OOS - ADMIN | 64 |
| 408 | AMBULANCE | 63 |
| 4B3A | ASSAULT UNKN | 62 |
| 25A2 | PSYCH-SUICIDAL | 59 |
| 32B3 | UNKNOWN PROBLEM | 59 |
| TF | TRASH FIRE | 58 |
| 67B1R | SM OUTSIDE FIRE | 56 |
| 800CR | MENTALLY DIST CRIT | 56 |
| 9D1 | CARD/RESP ARREST | 56 |
| 52C3S | COMMERC BLDG SMK DET | 55 |
| 71B1 | VEHICLE FIRE | 54 |
| 26C2 | SICK  ABNL BREATH | 53 |
| 21D3T | BLEEDING N/ALERT | 52 |
| 32B1 | UNKNOWN PROB AWAKE | 52 |
| 4D4A | ASSAULT +SOB | 52 |
| 30A2 | NOT DANGEROUS AREA | 51 |
| 910EA | WELL BEING CHECK EA | 51 |
| 911 | BROKEN WINDOW | 51 |
| 419DV | FIGHT W/WEAPONS DV | 49 |
| 4A2A | MINOR INJ ASSAULT | 49 |
| SCRT | DISPATCH scrt | 46 |
| 470EA | FRAUD EA | 45 |
| 67B1V | Sm. Outside Fire | 45 |
| T | DISPATCH TRUCK | 44 |
| 4D3A | ASSAULT NT ALERT | 43 |
| 9D2 | POSS DEATH | 43 |
| 30D3 | TRAUMA N/ALERT | 42 |
| 53B1 | LKI/LKO VEH | 42 |
| 17B1G | FALL ?DANGER INJ | 38 |
| 29D2P | MVA-ROLLOVER | 38 |
| 819 | ROLLING DRUNK PERSON | 38 |
| 4A3A | Non recent Assault | 37 |
| 67A1 | EXTINGUISHED FIRE | 37 |
| 55C1 | ELECTRIC HZ W/H2O | 36 |
| BAY | BAY RESCUE | 36 |
| 23D2A | OD UNCONSCIOUS | 35 |
| 802 | DEATH / CORONER | 35 |
| 17B1 | FALL BRAVO INJ | 34 |
| 25C2D | ALOC NO/UNK HX V/W | 34 |
| SF311 | SF311 SERVICE REQ | 33 |
| 25B6C | PSYCH-SCRT UNK | 32 |
| 25C4C | TEST | 32 |
| 801L | SUICIDE ATTEMPT | 32 |
| 7S | STATION DETAIL | 31 |
| 17D4G | FALL NOT ALERT | 30 |
| 32B2 | MEDICAL ALARM | 30 |
| 1A1 | ABDOMINAL PAIN | 29 |
| 52C3P | COMMERC BLDG PULL | 29 |
| 53O3 | HYDRANT LEAKING | 29 |
| 23C1A | OVERDOSE+NOT ALERT | 28 |
| 25A1D | NON-SUICDAL ALRT V/W | 28 |
| 106P | Postings | 27 |
| HYD | HYDRANT | 27 |
| 17B4G | GND LEVEL FALL UNK | 26 |
| 23D2I | OD UNCONSCIOUS | 26 |
| 29A2 | MVA-UNK #PTS | 26 |
| 53A6 | WATER PROBLEM | 26 |
| 55C2 | WIRE ARCING | 26 |
| 21A1T | BLEED-MINOR | 25 |
| 21B1T | BLEEDING | 25 |
| 23C7A | UNK OVERDOSE | 25 |
| 23C7I | UNK OVERDOSE | 25 |
| 23D1 | OD ARREST | 25 |
| 25A1W | PSYCH-WEAPONS | 25 |
| 25B6W | UNK STATUS WEAPONS | 25 |
| 3B2 | ANIMAL BITES | 25 |
| 587LV | TEST | 25 |
| 17D0 | FALL DELTA OR | 24 |
| 21D3M | BLEEDING N/ALERT | 24 |
| 25A2C | PSYCH-SUICIDAL | 24 |
| 52C3W | COMMERC BLDG WATER | 24 |
| 17A2G | GROUND LVL FALL | 23 |
| 23C1I | OVERDOSE+NOT ALERT | 23 |
| 25B3V | PSYCH-VIOLENT | 22 |
| 29D1H | VEH VS BLDG | 22 |
| 29D3 | HIGH VELOCITY | 22 |
| 17B4 | FALL UNKNOWN | 21 |
| 6C | HOME CHECK | 21 |
| 17D4 | FALL NOT ALERT | 20 |
| 29A1 | MVA-UNKN #PTS | 20 |
| 805 | TRUANCY | 20 |
| 26A5 | SICK WEAK | 19 |
| 902 | RETURN TO STATION | 19 |
| 903P | CITY LOT CHECK | 19 |
| 1C5 | ABD PAIN MALE>35 | 18 |
| 23B1I | INTENTIONAL OD | 18 |
| 3A2 | ANIMAL BITES | 18 |
| 53A7 | UNK SITUATION | 18 |
| 67B3 | OUTSIDE FIRE | 18 |
| 6T | TRO SERVICE | 18 |
| 9D2A | POSS DEATH | 18 |
| 1000 | YGC / JAIL BREAK | 17 |
| 200 | SIGNAL 200 / RAT | 17 |
| 25D3B | PSY-N/ALERT V/W | 17 |
| 29D2I | MVA MC/BIKE | 17 |
| 52B1S | RES SING SMK DET | 17 |
| 52C1S | HILIFE HAZ SMK DE | 17 |
| 913L | COMPLAINT UNKN | 17 |
| 30D0 | TRAUMA D/OR | 16 |
| 52C1G | HI LIFE HAZ GEN | 16 |
| 52C4S | RES MULT SMK DET | 16 |
| A1 | BUILD ALARM BOX | 16 |
| OOS | OUT OF SERVICE | 16 |
| 106E | EOD/EDD K-9 | 15 |
| 21B2T | BLEEDING | 15 |
| 23D0 | OVERDOSE D/OR | 15 |
| 25C2V | ALOC NO/UNK HX-VIO | 15 |
| 26A11 | SICK VOMITING | 15 |
| 26A8 | SICK PAIN | 15 |
| 4B1 | ASSAULT | 15 |
| 52B4U | BLD ALRM UNK | 15 |
| 52C4G | RES MULT GENERAL | 15 |
| 52C4U | RES MULT UNK | 15 |
| 53A2 | LIFT ASSIST | 15 |
| 53O5 | WATER MAIN BRK | 15 |
| 29D2 | MVA-HIGH MECH | 14 |
| 3A4 | SUPERFICIAL BITE | 14 |
| 3B1 | ANIMAL BITES | 14 |
| 406 | OFFICER NEEDS HELP | 14 |
| 69D5O | BOX-SIB (ODOR) | 14 |
| 6M | CIVIL SERVICE DETAIL | 14 |
| 9E3 | CARD ARR E/OR | 14 |
| BET | 1E, 1T, 1B | 14 |
| 19C4 | HEART+CARDIAC HX | 13 |
| 25C4D | ALOC BEH CHG V/ W | 13 |
| 3B3 | ANIMAL BITES | 13 |
| 53B3 | SVC CALL W/MED | 13 |
| 5A1 | BCK PN NO TRAUMA | 13 |
| 67B3U | OUTSIDE FIRE | 13 |
| 901 | CALL STATION | 13 |
| 16A1 | EYE INJURY-MOD | 12 |
| 17A2 | FALL MINOR INJRY | 12 |
| 187 | HOMICIDE | 12 |
| 219DV | STABBING DV | 12 |
| 25B0C | PSYCH -SCRT UNK O/R | 12 |
| 25B3C | PSYCH-VIOL/WEAP | 12 |
| 25C4 | ALOC BEH CHG | 12 |
| 25D3W | PSY-N/ALERT WEAPONS | 12 |
| 261L | SEXUAL ASSAULT ADULT | 12 |
| 29B1V | MVA-MULT PTS | 12 |
| 29D5 | MVA-TRAPPED | 12 |
| 4A3S | Non recent Sex Assau | 12 |
| 53C1 | H20 LK W ELEC HZ | 12 |
| 60B3O | O/S UKN GAS ODOR | 12 |
| 68A1 | O/S LIGHT SMOKE | 12 |
| 71C1 | VEHICLE FIRE | 12 |
| 801CR | SUICIDE ATT CRIT | 12 |
| 106N | Narcotics | 11 |
| 17D3 | FALL UNCONSCIOUS | 11 |
| 21B1M | BLEEDING | 11 |
| 21D5M | BLEED+ABNL BRETH | 11 |
| 21D5T | BLEED+ABNL BRETH | 11 |
| 222CR | PERSON W/KNIFE CRIT | 11 |
| 26A2 | SICK BP ABNL | 11 |
| 29D1B | MVA-BUS | 11 |
| 29D7 | MVA-UNCONSCIOUS | 11 |
| 30A3 | NON RECENT INJURY | 11 |
| 52B4G | BUILDING ALAR GEN | 11 |
| 52B4S | BLD ALRM SMK DET | 11 |
| 59O1O | MIN FUEL OUTSIDE | 11 |
| 67D2U | LG GRASS FIRE | 11 |
| 68C1 | O/S HEAVY SMOKE | 11 |
| 6E1 | INEFECT BREATHMG | 11 |
| 26A7 | SICK IMMOBIL | 10 |
| 31C1 | SYNCOPE-SOB | 10 |
| 33A1T | INTERFACILTY TX | 10 |
| 52C4P | RES MULT PULL | 10 |
| 650L | THREATS / HARASSMENT | 10 |
| 66A1 | ODOR INSIDE | 10 |
| BRIDGJ | BRIDGE JUMPER | 10 |
| MR | OOS - MECH REPAIR | 10 |
| 1025 | EMERGENCY BACKUP | 9 |
| 13A1 | DIABETIC PT EVAL | 9 |
| 21D4M | BLEEDING | 9 |
| 23C1V | VIOLENT OD | 9 |
| 23O1A | POISON-NO SYMPTOMS | 9 |
| 25A2V | PSYCH-VIOLENT | 9 |
| 29B2 | MVA+BLEEDING | 9 |
| 29O1 | MVA- NO INJURIES | 9 |
| 31D0 | UNCONSCIOUS D/OR | 9 |
| 31D1 | UNC  AGONAL BRE | 9 |
| 4B2A | ASSAULT W/BLEED | 9 |
| 60B1 | O/S GAS LEAK RESD | 9 |
| 67A2 | ILLEGAL BURNING | 9 |
| 68A2 | O/S SMK ODOR | 9 |
| 71D3 | VEHICLE FIRE | 9 |
| 21D4T | BLEEDING | 8 |
| 240L | ASSAULT / BATTERY | 8 |
| 29B5U | MVA-UNK #PTS | 8 |
| 30D2 | TRAUMA UNCONC | 8 |
| 4D2A | UNCONS-ASSAULT | 8 |
| 535 | HAZMAT INCIDENT | 8 |
| 67D2 | LG GRASS FIRE | 8 |
| TP | Traffic Pursuit | 8 |
| 18C2 | HEADACHE ABNL BREATH | 7 |
| 23C7V | VIOLENT OD | 7 |
| 25B6B | UNK STATUS V/W | 7 |
| 25C2 | ALOC NO/UNK HX | 7 |
| 26O28 | SICK WOUNDS INFX | 7 |
| 27D4S | CENTRAL STAB | 7 |
| 29D9 | MVA-AMS BREATH | 7 |
| 3A3 | BITE NON RECENT | 7 |
| 52B1U | RES SING UNK | 7 |
| 52C1P | HI LIFE HAZ PULL | 7 |
| 53O1 | L/O VEH UNOCCUPY | 7 |
| 61B1 | SMALL UNK SPILL | 7 |
| 67D2O | GRASS FIRE | 7 |
| 6C1 | SOB | 7 |
| 6P | POSTING ASSIGNMENT | 7 |
| 106V | Evictions | 6 |
| 11E1 | CHOKING COMP OBSTR | 6 |
| 13C1C | DBETC N/ALRT+CMB | 6 |
| 17D1 | FALL >30 FT | 6 |
| 17D5 | FALL CHEST/NECK | 6 |
| 17D6 | LONG FALL | 6 |
| 18A1 | HEADACHE | 6 |
| 1D1 | ABD PAIN N/ALERT | 6 |
| 217M | GSW NOT ALERT | 6 |
| 219M | STABBING | 6 |
| 21A1M | BLEED-MINOR | 6 |
| 23C1G | INT/FENTL+NT ALERT | 6 |
| 23E1A | ACCIDENTAL OD | 6 |
| 25D2 | SUICIDE UNCONSCIOUS | 6 |
| 26A3 | SICK DIZZY | 6 |
| 29D0 | MVA D/OR | 6 |
| 29D8 | MVA-AMS SOB | 6 |
| 30D1 | TRAUMA  ARREST | 6 |
| 31A1 | SYNCOPE >35 | 6 |
| 31C2 | SYNCOPE >35+HX | 6 |
| 33C1T | INTERFACILTY TX | 6 |
| 34B5 | MVA  UNKNOWN | 6 |
| 4A2S | SEXUAL ASSAULT | 6 |
| 52B1G | RES SING GENERAL | 6 |
| 52C3U | COMMERC BLDG UNKNOWN | 6 |
| 55B5 | ELEC HZRD INV | 6 |
| 60D4O | MUL RESD GAS ODOR | 6 |
| 67D2B | LG GRASS FIRE | 6 |
| 9D2E | POSS DEATH | 6 |
| SURF | SURF RESCUE | 6 |
| 13D1 | DIABETIC-UNCONC | 5 |
| 17A4G | FALL PBLIC ASIST | 5 |
| 1C3 | ABD FAINTING | 5 |
| 23C2I | OD ABNL BREATHING | 5 |
| 23D3A | OD COLOR CHANGE | 5 |
| 26A4 | SICK FEVER/CHILL | 5 |
| 29D1 | MVA-MAJ INCIDENT | 5 |
| 31A3 | SYNCOPE <35 | 5 |
| 34D4 | MVA  POSS DEATH | 5 |
| 418EA | FIGHT NO WEAPON EA | 5 |
| 53O6 | FLOODED ROADWAY | 5 |
| 59B2O | CNT SM FUEL OUT | 5 |
| 59D4O | FUEL IN SEWER | 5 |
| 60D1O | HI LIFE GAS LEAK | 5 |
| 67B1P | SM OUTSIDE FIRE | 5 |
| 7A1 | BURNS | 5 |
| 82C3 | SML BRUSH/GRASS | 5 |
| 9O1X | EXPECTED DEATH | 5 |
| CD | OOS - COMPANY DRILL | 5 |
| 13C2C | DBETIC COMBATIVE | 4 |
| 17A3G | GND LVL FALL >6H | 4 |
| 17B3G | ON GROUND/FLOOR | 4 |
| 17D4P | FALL NOT ALERT | 4 |
| 1C1 | POSS ANEURYSYM | 4 |
| 21B2M | BLEEDING | 4 |
| 23C7 | UNK OVERDOSE | 4 |
| 23D1A | OD ARREST | 4 |
| 23D1I | OD ARREST | 4 |
| 25B3W | PSYCH-WEAPONS | 4 |
| 25B4 | JUMPER (THREAT) | 4 |
| 25C4V | ALOC BEH CHG VIO | 4 |
| 27D3S | STAB NOT ALERT | 4 |
| 29B5V | MVA-UNK #PTS | 4 |
| 31A2 | SYNCOPE >35 +HX | 4 |
| 418L | FIGHT NO WEAPON | 4 |
| 488L | PETTY THEFT | 4 |
| 518HRL | H&R VEH ACCIDENT | 4 |
| 518L | VEH ACCIDENT | 4 |
| 52B1K | RES SING KEYPAD | 4 |
| 52C1U | HI LIFE HAZ UNK | 4 |
| 55C2V | WIRE ARCING | 4 |
| 59B1O | UNCNT SM FUEL OUT | 4 |
| 59C3O | LG FUEL OUT UNK | 4 |
| 60C1O | RES GAS ODOR | 4 |
| 60C2 | O/S GAS LEAK COMM | 4 |
| 650EA | THREATS EA | 4 |
| 67B3O | OUTSIDE FIRE UNK | 4 |
| 6F | FINANCIAL DETAiL | 4 |
| 71D5 | LRG FUEL VF | 4 |
| 77C2 | MVA INJURY LEAK | 4 |
| 77D6 | VEH VS BLDG | 4 |
| 7C | COURT DETAIL | 4 |
| 7H | HOSPITAL DETAIL | 4 |
| 82C3U | SML BRUSH/GRASS | 4 |
| 851L | STOLEN VEHICLE | 4 |
| 9D2C | POSS DEATH | 4 |
| 10D5 | CP CARDIAC HX | 3 |
| 12D4E | SZR UNKNOWN >35 | 3 |
| 13C1 | DBETIC PT N/ALRT | 3 |
| 17B4P | FALL UNKNOWN | 3 |
| 19C7 | UNK HEART PROB | 3 |
| 21D2M | BLEEDING UNCON | 3 |
| 21D2T | BLEEDING UNCON | 3 |
| 23C1 | OVERDOSE+NOT ALERT | 3 |
| 23C1O | NOT ALERT POISON ERR | 3 |
| 23C2A | OD ABNL BREATHING | 3 |
| 23C2V | VIOLENT OD | 3 |
| 23C7D | ACC FENT OD | 3 |
| 23D2 | OD UNCONSCIOUS | 3 |
| 245EA | AGG ASSAULT / ADW EA | 3 |
| 24B2 | LABOR UNK STATUS | 3 |
| 25B2C | MINOR BLEED | 3 |
| 25B4V | PSYCH JUMP VIOLENT | 3 |
| 25C1 | ALOC MENTAL HLTH HX | 3 |
| 25C1V | ALOC MENTAL-VIO HX | 3 |
| 25D6 | PSYCH JUMPER | 3 |
| 26A9 | SICK TRANS ONLY | 3 |
| 29B0 | MVA B OR | 3 |
| 29D6 | MVA-NOT ALERT | 3 |
| 2C1 | ALLERGY SOB | 3 |
| 2D2 | ALLERGY DIF SPEAK | 3 |
| 2E1 | ALLERGY RESUS | 3 |
| 30D4 | TRAUMA SOB | 3 |
| 33C3T | INTERFACILTY TX | 3 |
| 33C6T | INTERFACILTY TX | 3 |
| 470L | FRAUD | 3 |
| 4D0 | ASSAULT DELTA OR | 3 |
| 52B4P | BUILD ALRM PULL | 3 |
| 52B4W | BLD ALRM WATER | 3 |
| 52C3K | COMMERC BLDG KEYPAD | 3 |
| 52C4W | RES MULT WATER | 3 |
| 54B2H | SINKHOLE | 3 |
| 55A1 | ELEC POLE HZRD | 3 |
| 55B1 | ELECTRIC ARCING | 3 |
| 55B4 | ELECTRICAL ODOR | 3 |
| 56A1 | PSIE | 3 |
| 58B2 | POSS EXTRACTION | 3 |
| 59C1O | UNCNT SM FUEL OUT | 3 |
| 5A2 | BACK PAIN OLD | 3 |
| 600 | ROADBLOCK | 3 |
| 60B4 | UNK SITUATION | 3 |
| 60D3O | COMM GAS ODOR | 3 |
| 67B2U | SM O/S FIRE HzMt | 3 |
| 67D2V | LG GRASS FIRE | 3 |
| 69D6O | BOX-SIB (ODOR) | 3 |
| 6D1 | SOB NOT ALERT | 3 |
| 6D2 | SOB DIF SPEAKING | 3 |
| 6E | EOD / EOD DOG | 3 |
| 6V | EVICTION SERVICE | 3 |
| 71C4 | VEH FIRE THREAT | 3 |
| 7C3 | MAJOR BURNS >18% | 3 |
| 7D4 | BURN NOT ALERT | 3 |
| 852L | AUTO BOOST / STRIP | 3 |
| 910L | WELL BEING CHECK | 3 |
| 916L | SUSPICIOUS VEHICLE | 3 |
| SIA | SMOKE IN AREA | 3 |
| XS | STAGE for PD | 3 |
| 106K | Keepers | 2 |
| 10C1 | CP ABNL BREATHNG | 2 |
| 10C3 | CP CP >=35 NO SOB | 2 |
| 10D4 | CP CLAMMY SKIN | 2 |
| 12D2 | SEIZURE MULTIPLE | 2 |
| 13C3 | DBETIC ABNL BRTH | 2 |
| 16B1 | EYE INJURY-SEVERE | 2 |
| 17A2P | FALL MINOR INJRY | 2 |
| 17B1A | FALL ?DANGER INJ | 2 |
| 17B2 | FALL+ BLEED | 2 |
| 17B4A | FALL UNKNOWN | 2 |
| 17D2 | FALL ARREST | 2 |
| 18C1 | HEADACHE NOT ALERT | 2 |
| 18C3U | UNKNOWN | 2 |
| 19C2 | HEART ABNL BREATHING | 2 |
| 1C4 | ABD PAIN F12-50 | 2 |
| 21B1 | BLEEDING | 2 |
| 23C1W | WEAP OD+NOT ALR | 2 |
| 23C5I | NARCOTIC OD | 2 |
| 23C5V | VIOLENT OD | 2 |
| 23C7G | INT FENT OD | 2 |
| 23C8 | OD POISON CTR | 2 |
| 25A0 | PSYCH-SCRT UNK O/R | 2 |
| 25A1B | PSYCH-VIO/WEP | 2 |
| 25A2D | PSYCH-SUIC V/W | 2 |
| 25A2W | PSYCH-WEAPONS | 2 |
| 25B1 | PSYCH-VIOLENT | 2 |
| 25B2 | PSYCH-SUICIDAL | 2 |
| 25B6D | PSYCH-SCRT UNK V/W | 2 |
| 25C1C | ALOC MENTAL HLTH HX | 2 |
| 25C2B | ALOC NO/UNK HX V&W | 2 |
| 25D1 | PSYCH/SUICIDE ARREST | 2 |
| 25O1 | PSYCH-STABLE | 2 |
| 25O1C | PSYCH-STABLE | 2 |
| 26A6 | SICK NAUSEA | 2 |
| 26D0 | SICK EVAL DLT/OR | 2 |
| 27B2G | PERIPH GSW OLD | 2 |
| 27B2S | PERIPH STAB OLD | 2 |
| 27D2G | GSW UNCON | 2 |
| 27D2S | STABBING UNCON | 2 |
| 27D3G | GSW NOT ALERT | 2 |
| 27D5S | STAB-MULTIP WNDS | 2 |
| 288L | SEXUAL ASSAULT JUVE | 2 |
| 29A2V | MVA-MULT PTS | 2 |
| 29D1G | ST CAR/LT RAIL | 2 |
| 29D2T | MTRN/LT RL VS PED | 2 |
| 2D4 | SNAKE BITE | 2 |
| 30A1 | TRAUMA/INJURY | 2 |
| 30B2 | TRAUMA+BLEED | 2 |
| 31D5 | COLOR CHANGE | 2 |
| 33D0 | INTERFACILTY TX | 2 |
| 34B1 | MVA  + INJURY | 2 |
| 3D3 | ANIMAL BITE+AMS | 2 |
| 488EA | PETTY THEFT EA | 2 |
| 519HRL | H&R INJURY ACCIDENT | 2 |
| 52C1O | HI LIFE HAZ OTHER | 2 |
| 52C3O | COMMERC BLDG OTHER | 2 |
| 52C4C | RES MULT CARBON | 2 |
| 52C4K | RES MULT KEYPAD | 2 |
| 55B1R | ELECTRIC ARCING | 2 |
| 55C2O | WIRE ARCING | 2 |
| 57C2 | OPEN AREA | 2 |
| 5C4 | BACK PAIN-DIF BREATH | 2 |
| 60C1 | RESD GAS LEAK | 2 |
| 60C3O | OUT GAS LEAK >5G | 2 |
| 60D4 | MUL RESD GAS LEAK | 2 |
| 66A1C | ODOR INSIDE | 2 |
| 66A2C | ODOR OUTSIDE | 2 |
| 67A2U | ILLEGAL BURNING | 2 |
| 67B1A | SM OUTSIDE FIRE | 2 |
| 67B2 | SM O/S FIRE HzMt | 2 |
| 67B3R | OUTSIDE FIRE | 2 |
| 68A3 | UNK SITUATION | 2 |
| 69D13 | FULL BOX | 2 |
| 69D1E | EXTINGUISHED FIRE | 2 |
| 69D5L | BOX - ELECTRICAL | 2 |
| 71D4 | COMM VF | 2 |
| 7A5 | NON-RECENT BURN | 2 |
| 7C2 | BURNS DIFF BREATH | 2 |
| 7E1 | PERS ON FIRE | 2 |
| 7M | MEAL BREAK | 2 |
| 7T | TRAINING DETAIL | 2 |
| 809L | MISSING ADULT | 2 |
| 81C2 | VEH FLOOD WTR | 2 |
| 82C2 | SML FIRE THRT STRUCT | 2 |
| 82C3V | SML BRUSH/GRASS | 2 |
| 8D6U | INHALATION UNK | 2 |
| 917L | SUSPICIOUS PERSON | 2 |
| 9O1Z | EXPTD DEATH/POLST | 2 |
| AST | ASSIST A CITIZEN | 2 |
| CLIFF | CLIFF RESCUE | 2 |
| CW | COVER WINDOW | 2 |
| 100EA | ELDER ABUSE ALARM | 1 |
| 106W | Warrants | 1 |
| 10D1 | CP NOT ALERT | 1 |
| 10D2 | CP DIFF SPEAKING | 1 |
| 11D1U | CHOKING PART OBSTR | 1 |
| 12A2 | POST SEIZURE HX UNK | 1 |
| 12A5E | IMPENDING SEIZURE | 1 |
| 12B1 | SZR UNVERIFIED <35 | 1 |
| 12B1E | SZR UNVERIFIED<35+HX | 1 |
| 12D4 | SZR UNKNOWN | 1 |
| 13C0 | DIABETIC PT EVAL | 1 |
| 13C2 | DBETIC ABNL BHVR | 1 |
| 14C1 | NEAR DROWNING SOB | 1 |
| 16D0 | EYE INJ DELTA OR | 1 |
| 17A1G | FALL INJ DEFORM | 1 |
| 17A3 | FALL >6HRS | 1 |
| 17B2A | FALL+ BLEED | 1 |
| 17B2G | FALL+ BLEED | 1 |
| 17B3 | FALL DOWN STAIRS | 1 |
| 17D5A | FALL CHEST/NECK | 1 |
| 18C2G | GRTR THAN 4.5hrs | 1 |
| 18C4L | LESS THAN 4.5hrs | 1 |
| 19C3 | CHEST PAIN >=35 | 1 |
| 19D4 | HEART + CLAMMY | 1 |
| 1A2 | TESTICLE/GROIN | 1 |
| 1C2 | DIAGN ANEURYSYM | 1 |
| 1C6 | ABD PAIN FEMALE>35 | 1 |
| 207L | KIDNAPPING | 1 |
| 20B1H | EXPOSURE-HEAT | 1 |
| 219L | STABBING | 1 |
| 21A1 | BLEED-MINOR | 1 |
| 21A2T | BLEED-MINOR | 1 |
| 21B3T | BLEED DISORDER | 1 |
| 21D0 | BLEED D/OR | 1 |
| 21D1M | BLEEDING ARREST | 1 |
| 21D3 | BLEEDING N/ALERT | 1 |
| 221L | PERSON W/GUN | 1 |
| 23B1V | VIOLENT OD | 1 |
| 23C0 | OVERDOSE C/OR | 1 |
| 23C1D | ACC/FENT+NT ALERT | 1 |
| 23C1Q | VIOL/FENTL+NT ALR | 1 |
| 23C1S | WEAP/FENT+NT ALR | 1 |
| 23C2D | ACC/FENT AB BREA | 1 |
| 23C3I | OD ANTIDEPRESSANT | 1 |
| 23C4I | OD STIMULANTS | 1 |
| 23C4O | OD STIMULANTS POISON | 1 |
| 23C5A | NARCOTIC OD | 1 |
| 23C6A | ACID/ALKALI OD | 1 |
| 23C7Q | VIOLENT FENT OD | 1 |
| 23C8V | VIOLENT OD | 1 |
| 23D3I | OD COLOR CHANGE | 1 |
| 23E0 | OD ABNL BREATHING | 1 |
| 240DVL | ASSAULT / BATTERY DV | 1 |
| 245CA | AGG ASSAULT / ADW CA | 1 |
| 24A1 | BLEED-1SR TRI | 1 |
| 24C3 | AB PAIN/CRAMPING | 1 |
| 24D0 | PREGNANCY D OR | 1 |
| 24D3 | LABOR-DELIVERING | 1 |
| 25A2B | PSYCH-SUIC V/W | 1 |
| 25A3V | SUICIDE IDEATN - VIO | 1 |
| 25B1C | PSYCH-SERIOUS BLEED | 1 |
| 25B1V | PSYCH-VIOLENT | 1 |
| 25B2D | MIN BLEED VIO OR WEA | 1 |
| 25B3D | PSYCH-VIOL/WEAP | 1 |
| 25B4W | PSYCH JUMP WEAPONS | 1 |
| 25B5 | ATT HANG ALERT | 1 |
| 25C0D | ALOC OVRD Vio or Wea | 1 |
| 25C1D | ALOC MTL HLTH HX V/W | 1 |
| 25C2W | ALOC NO/UNK HX-WEA | 1 |
| 25C4B | ALOC BEH CHG V & W | 1 |
| 25C4W | ALOC BEH CHG WEA | 1 |
| 25D0 | PSYCH D/OR | 1 |
| 25D5 | NEAR HANG ALERT | 1 |
| 25O1B | PSYCH-STABLE | 1 |
| 25O1V | PSYCH-STABLE | 1 |
| 25O2C | SUIC NOT THREAT | 1 |
| 26A10C | SUSP CORONA VIRUS | 1 |
| 26A12 | POSS MENINGITIS | 1 |
| 26O11 | SICK DIARRHEA | 1 |
| 26O12 | SICK EARACHE | 1 |
| 26O23 | SICK PENILE PAIN | 1 |
| 26O24 | SICK RASH | 1 |
| 26O27 | SICK TOOTHACHE | 1 |
| 26O6 | SICK CATHETER | 1 |
| 27B1G | CENTRAL GSW OLD | 1 |
| 27B1S | CENTRAL STAB OLD | 1 |
| 27B4S | STABBING UNKNOWN | 1 |
| 27D0S | STABBING D/OR | 1 |
| 27D3Y | STAB SELF N/ALERT | 1 |
| 27D4G | CENTRAL GSW | 1 |
| 27D4I | IMPALED | 1 |
| 28C1U | CVA N ALERT UNKNOWN | 1 |
| 28C2L | CVA  SOB ACUTE | 1 |
| 29A0 | MVA-UNK #PTS | 1 |
| 29B1U | MVA-UNK # PTS | 1 |
| 29B3 | MVA+HAZARD | 1 |
| 29D1D | MVA-TRAIN | 1 |
| 29D2N | MVA-EJECTION | 1 |
| 29D5U | MVA-TRAPPED | 1 |
| 29D5V | MVA-TRAPPED | 1 |
| 2C2 | ALLERGY HX REACT | 1 |
| 2D0 | ALLERGY DELTA OR | 1 |
| 2D1 | ALLERGY NOT ALERT | 1 |
| 31C3 | FEMALE ABDOM PAIN | 1 |
| 31E0 | UNCONCIOUS E/OR | 1 |
| 32B4 | UNKNOWN PROBLEM | 1 |
| 32D0 | DELTA OVERRIDE | 1 |
| 33A2T | NOT AUTH FOR 911 | 1 |
| 33C1 | INTERFACILTY TX | 1 |
| 33C2T | INTERFACILTY TX | 1 |
| 33C7T | INTERFACILTY TX | 1 |
| 33D0T | INTERFACILTY TX | 1 |
| 34B0 | MVA  BRAVO OR | 1 |
| 34D0 | MVA  DELTA OR | 1 |
| 368EAL | ELDERLY ABUSE | 1 |
| 3A1 | BITE W/DEFORMITY | 1 |
| 3D2 | ANIMAL BITE UNCON | 1 |
| 404 | RIOT | 1 |
| 410 | CONFIRMED REQUEST | 1 |
| 415L | NOISE NUISANCE | 1 |
| 416L | CITIZEN STANDBY | 1 |
| 459L | BURGLARY | 1 |
| 487EA | GRAND THEFT EA | 1 |
| 4B2 | ASSAULT W/BLEED | 1 |
| 4B3S | SEXUAL ASSAULT UNKN | 1 |
| 4D0A | ASSAULT DELTA OR | 1 |
| 4D3S | SX ASLT NT ALERT | 1 |
| 52B1 | RESIDENTIAL SING | 1 |
| 52B1W | RES SING WATER | 1 |
| 52B4C | BUILD ALARM CARB | 1 |
| 52B4L | DUCT DETECTOR | 1 |
| 52B4O | BUILD ALRM OTHER | 1 |
| 52C1C | HI LIFE HAZ CARB | 1 |
| 52C1K | HI LIFE HAZ KEYPD | 1 |
| 52C3H | COMMERC  MULT HEAT | 1 |
| 53A0 | ASSIST ALPA OR | 1 |
| 53A4 | SM ANIMAL RESCUE | 1 |
| 53A5S | PUT BACK TO BED | 1 |
| 53A5T | SERVICE CALL | 1 |
| 53A5Z | SERVICE CALL | 1 |
| 53B4A | SCAFFOLD NO INJ | 1 |
| 53B4G | URGENT SVC CALL | 1 |
| 53C2 | SVC CAL MLT UNITS | 1 |
| 53O7 | OTHER NOT LISTED | 1 |
| 54B2L | LRG BLD COLLAPSE | 1 |
| 54D1C | CONFINED SPACE RSC | 1 |
| 54D1H | SINKHOLE ENTRAP | 1 |
| 54D1T | TRENCH COLLAPSE | 1 |
| 55A1R | ELEC POLE HZRD | 1 |
| 55B1O | ELECTRIC ARCING | 1 |
| 55B2U | WIRE DOWN | 1 |
| 55C0 | ELEC HZRD INV | 1 |
| 55C1O | ELECTRIC HZ W/H2O | 1 |
| 55C4 | UNDERGROUND | 1 |
| 56B3 | ELEV/ESC UNK | 1 |
| 56D2 | ELEVATOR ACCIDENT | 1 |
| 57B2 | EXPLOSION | 1 |
| 57B2F | EXPLOSION | 1 |
| 57C1F | OTHER VEH EXP | 1 |
| 57C3 | MANHOLE/VAULT | 1 |
| 57D1F | EXPL HI LIFE HZD | 1 |
| 588L | TRAF VIOLATION TOW | 1 |
| 58B4 | ENTRAP NON-THREAT | 1 |
| 58D1 | ENTRAPMENT | 1 |
| 594L | VANDALISM | 1 |
| 59B3O | FUEL ODOR OUTSIDE | 1 |
| 59O1I | MIN FUEL INSIDE | 1 |
| 601L | TRESPASSER | 1 |
| 60B2O | O/S LP TANK ODOR | 1 |
| 60B3 | O/S UKN GAS ODOR | 1 |
| 60C2O | O/S GAS ODOR COMM | 1 |
| 60C3 | OUT GAS LEAK >5G | 1 |
| 60C4 | DISTRIB PIPELINE | 1 |
| 60C5 | HIGH PRESSURE LINE | 1 |
| 60D2O | HI RISE GAS ODOR | 1 |
| 60D3 | COMM GAS LEAK | 1 |
| 61B1D | SMALL UNK SPILL | 1 |
| 61C1 | HAMZAT CONTAIN | 1 |
| 61D2 | UNCTN HZMT | 1 |
| 62B1 | INVEST UNK RESCUE | 1 |
| 62D1A | HI ANGLE RESCUE | 1 |
| 64D7M | BOAT FIRE OCEAN | 1 |
| 64D7S | BOAT FIRE OCEAN | 1 |
| 67A2B | ILLEGAL BURNING | 1 |
| 67A2O | ILLEGAL BURNING | 1 |
| 67A2V | ILLEGAL BURNING | 1 |
| 67B0 | SM OUTSIDE FIRE | 1 |
| 67B0A | SM OUTSIDE FIRE | 1 |
| 67B2B | SM O/S FIRE HzMt | 1 |
| 67B2O | SM O/S FIRE HzMt | 1 |
| 67B3V | OUTSIDE FIRE | 1 |
| 67D2P | LG GRASS FIRE | 1 |
| 67D2R | LG GRASS FIRE | 1 |
| 67D3O | LG OUTSIDE FIRE | 1 |
| 69D10O | BOX-SIB (ODOR) | 1 |
| 69D12 | BOX-PARKING GARAGE | 1 |
| 69D1O | BOX-SIB (ODOR) | 1 |
| 69D2O | BOX-SIB (ODOR) | 1 |
| 69D3O | BOX-SIB (ODOR) | 1 |
| 69D5E | EXTINGUISHED FIRE | 1 |
| 69E10P | BOX-PERSON ON FIRE | 1 |
| 6C1E | SOB +COPD | 1 |
| 6C1O | SOB +LUNG PROB | 1 |
| 6K | PRSN/PROPERTY KEEPER | 1 |
| 70C3L | OTH VEH ON TRACK | 1 |
| 70C3U | OTH VEH ON TRACK | 1 |
| 71A1 | VEH FIRE EXTING | 1 |
| 71C2 | VF/PRKNG GARAGE | 1 |
| 71C3 | DELIVERY TRK VF | 1 |
| 73A1C | VESSEL CHECK | 1 |
| 73D5C | VSSL IN DISTRESS | 1 |
| 74C2O | SUSP PACKAGE | 1 |
| 75D3S | TRAIN FIRE | 1 |
| 77A0 | MINOR MVA | 1 |
| 77A2 | MINOR MVA | 1 |
| 77O1 | MVA BLK TRAFFIC | 1 |
| 77O2 | MVA NO INJURIES | 1 |
| 7A3 | MINOR BURNS | 1 |
| 7B2 | BURNS UNK | 1 |
| 807L | MISSING JUVENILE | 1 |
| 81E1 | SNK VEH OCCUPIED | 1 |
| 81E2 | VEH IN FLOODWTR | 1 |
| 82B1 | UNK SITUATION | 1 |
| 82B1O | UNK SITUATION | 1 |
| 82C3O | SML BRUSH/GRASS | 1 |
| 82D7 | LG GRASS STRCT THREA | 1 |
| 82D8 | LG BRUSH/GRASS | 1 |
| 82D8U | LG BRUSH/GRASS | 1 |
| 8D5 | INHAL MULTI PTS | 1 |
| 903PH | Public Health Violat | 1 |
| 905L | MEET W/CITY EMPLOYEE | 1 |
| 915L | HOMELESS COMPLAINT | 1 |
| 9B1G | OBVIOUS DEATH | 1 |
| 9D2G | POSS DEATH | 1 |
| 9D2X | POSS DEATH | 1 |
| 9D2Z | POSS DEATH | 1 |
| 9O1Y | EXPTD DEATH/DNR | 1 |
| BART1 | TRANSBAY TUBE | 1 |
| BAYPD | BAY RESCUE | 1 |
| BOX1 | AUX STREET BOX | 1 |
| BRIDGE | BRIDGE JUMPER | 1 |
| DC | DRILL COLLEGE | 1 |
| EF | EXTINGUISHED FIRE | 1 |
| HAZAR | CHECK A HAZARD | 1 |
| HZ1 | HAZMAT INCIDENT | 1 |
| MEDPD | (null) | 1 |
| PD | ASSIST POLICE | 1 |
| PSIE | ELEV EXTRACTION | 1 |

### `disposition` (38 distinct values)

| `disposition` | Rows |
|---|---|
| HAN | 550,194 |
| GOA | 310,250 |
| CIT | 165,373 |
| (null) | 138,443 |
| UTL | 130,260 |
| REP | 119,106 |
| ADV | 92,606 |
| NOM | 69,663 |
| ND | 62,158 |
| PAS | 40,015 |
| CAN | 21,838 |
| ARR | 16,812 |
| NCR | 14,536 |
| ABA | 8,467 |
| SFD | 2,420 |
| ADM | 2,069 |
| 22 | 1,451 |
| TOW | 420 |
| GEN | 215 |
| DUP | 108 |
| 47A | 89 |
| SCT | 41 |
| CHP | 35 |
| VAS | 30 |
| CRM | 22 |
| INC | 10 |
| ENC | 9 |
| FIR | 8 |
| OTS | 6 |
| CLN | 4 |
| HOT | 2 |
| OME | 2 |
| POL | 2 |
| TH2 | 2 |
| CRT | 1 |
| MAP | 1 |
| OOS | 1 |
| RRP | 1 |

### `onview_flag` (3 distinct values)

| `onview_flag` | Rows |
|---|---|
| N | 1,105,286 |
| Y | 596,453 |
| HSOC | 44,931 |

### `police_district` (11 distinct values)

| `police_district` | Rows |
|---|---|
| SOUTHERN | 266,813 |
| MISSION | 230,300 |
| NORTHERN | 219,360 |
| BAYVIEW | 208,608 |
| CENTRAL | 164,059 |
| TARAVAL | 137,743 |
| INGLESIDE | 130,679 |
| PARK | 116,398 |
| RICHMOND | 115,037 |
| TENDERLOIN | 108,176 |
| (null) | 49,497 |

### `priority_final` (8 distinct values)

| `priority_final` | Rows |
|---|---|
| C | 1,106,638 |
| B | 413,193 |
| A | 226,788 |
| 1 | 17 |
| 3 | 17 |
| E | 13 |
| 2 | 3 |
| 3A | 1 |

### `priority_original` (9 distinct values)

| `priority_original` | Rows |
|---|---|
| C | 1,114,117 |
| B | 413,284 |
| A | 198,410 |
| 3 | 9,932 |
| 2 | 4,845 |
| I | 3,000 |
| E | 2,153 |
| 1 | 927 |
| T | 2 |

### `sensitive_call` (2 distinct values)

| `sensitive_call` | Rows |
|---|---|
| False | 1,700,251 |
| True | 46,419 |

### `supervisor_district` (12 distinct values)

| `supervisor_district` | Rows |
|---|---|
| 6 | 276,407 |
| 5 | 263,600 |
| 9 | 208,111 |
| 3 | 203,519 |
| 10 | 195,917 |
| 8 | 118,983 |
| 2 | 112,795 |
| 7 | 89,346 |
| 1 | 84,191 |
| 11 | 75,501 |
| (null) | 60,973 |
| 4 | 57,327 |

## Sources

- Portal metadata: https://data.sf.gov/api/views/2zdj-bwza.json
- Dataset page: https://data.sfgov.org/d/2zdj-bwza
- Dataset explainer: https://sfdigitalservices.gitbook.io/dataset-explainers/law-enforcement-dispatched-calls-for-service (linked in the description; not downloaded)

