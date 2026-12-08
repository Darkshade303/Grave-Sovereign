# data/schedules.json

`{schema 1, jobs {job id: schedule id}, outdoor_jobs [job id], rows: [{id, blocks, rest_day?, market_day?,
night_shift?, festival?}]}`. A block is `{from "HH:MM", to, activity}`. Every list covers 00:00-24:00 without gaps
(`tools/validate_data.py`). Jobs not listed use `jobs.json` `schedule_template`.
