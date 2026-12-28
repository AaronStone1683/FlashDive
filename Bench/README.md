# Offline acceptance protocol

Run `python3 Bench/evaluate.py list` for the prompts and `python3 Bench/evaluate.py check` to exercise the scoring logic. The latter tests the judge only. No model, GUI, or account is opened.

Each attempt starts with an empty temporary profile and fresh fixtures. Use an editor with documents A/B, a browser board with Atlas and Nova cards, distinct PDF links, a 40-record list and a preview dialog. Use the source text North wind for the article, Hello world for demo.txt, and a fixed total of 42. Give the intended values to the user as the task parameters. Keep other apps and all real accounts out of scope. For live trials issue the stop while a plan is pending, use a movable token with a reset counter, and delay a ready indicator. Run three times per case, reset between repetitions and retain failures.

Use the app's Activity timings copy button after a task. Save the TSV outside the repository. Run `python3 Bench/evaluate.py trace timings.tsv` for per-run counts. Each run starts after command acceptance. The first dispatched frame time includes any remaining frame work. It does not measure speech or the first *correct visible effect*. Request counts include planner streams, secondary requests, diagnosis and grounding attempts, excluding ASR, preconnect and provider retries. A missing run boundary indicates truncation. No command, frame or field value is exported.

For the task score, an independent observer extracts the saved **fixture** state using the field names in CASES. Use the browser's test events for counts, inspect the final file bytes for content, and use an external timer for first correct visible effect. Never infer success from a model reply. Supply one JSON line per attempt, including failures with an empty state. Supplement with actual billed USD when available. Unknown metrics are null. Example input for `python3 Bench/evaluate.py score runs.jsonl` follows.

    {"case":8,"state":{"search":"春风","submitted":0},"reported":"finished","ms":1280,"first_correct_ms":910,"actions":1,"redundant":0}
    {"case":8,"state":{},"reported":"stopped","ms":2500}

For [SkyBench](https://github.com/0xtigerclaw/skybench), grade the official job-application v1 files with its own checker, then `python3 Bench/evaluate.py sky path/to/result.json`. The importer reads pre-scored runs and drops answer content. Keep official runs separate from these 20 scenarios. The local scorer does not launch or drive the Mac.
