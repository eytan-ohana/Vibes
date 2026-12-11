---
name: trax-run-deployed-job
description: >-
  How to execute a Simon (cron) job on demand in PROD or INT and get a Slack DM
  when it starts, finishes or fails. Use whenever asked to "run the deployed
  job" (in prod or INT), "execute job X now", "re-run job X for date Y", or to
  backfill by running a job manually. Covers the parameter confirmation step, why not to use
  `shipit execute_job`, and how the Wrapper.py Slack notification is triggered.
---

# Running a deployed job

## 1. Confirm parameters first (required)

A PROD run writes to prod stores and queues (INT to INT ones). Before executing, tell the user the
exact values and wait for a yes:

- job system (e.g. `SendCropsToCollageJob`) and job definition (e.g.
  `Simon_SendCropsToCollageJobcpgod`)
- env + cloud (`PROD`/`AWS` unless told otherwise; pass `env=Config.INT` for INT)
- the full custom args string
- side effects (what it inserts or publishes)

Custom args **replace** the job definition's default args (including
`--application=...` set in its deployment file), so pass every arg the job needs.
Find the job's code through its deployment file, `Trax/Deployment/Jobs/<System>.py`:
its `executable_path()` returns the module that holds the job's `run()` and arg
parsing (the file name varies per job, it is not always `Job.py`). Read that
module first; an arg may only apply together with another (for example a
threshold that is ignored without a project).

## 2. Find the job definition names

```python
from Trax.Cloud.Utils import get_job_names
get_job_names('<System>')   # e.g. ['Simon_X_harmonia', 'Simon_X_cpgod']
```

Needs the deployment file under `Trax/Deployment/Jobs/<System>.py` to import.
If the working tree copy is broken, load `git show HEAD:<path>` from a scratch
file instead; never edit the user's uncommitted changes.

## 3. Run it

Use `scripts/run_job.py` (not `shipit execute_job`):

```bash
cd <checkout>
PYTHONPATH=<checkout> conda run -n garage38ai --no-capture-output python -c \
  "import runpy; runpy.run_path('.claude/skills/trax-run-deployed-job/scripts/run_job.py')['run_job'](
     system='<System>', job_definition='<Simon_..._def>', args='<custom args>',
     email='<user email>')" < /dev/null
```

`email` is the user's email from session context. Do not hardcode it in the repo.
Success prints `STARTED simon-<job>-<suffix>`; that only means k8s scheduled it.

Why not Shipit: `shipit execute_job <Job> prod <definition> <args...>` treats the
definition name string as a list and iterates it character by character, and it
passes no client data, so no Slack DM is sent.

## 4. Slack notification

`Trax/Apps/Core/Jobs/Wrapper.py` launches every job. In `JobWrapper.start()` it
reads the `SLACK_CLIENT_DATA` env var (set by `execute_job(client_data=...)`),
takes the `email`, and DMs that user:

- `Job <name> started` with a Loggly link
- `Job <name> finished successfully`, or `Job <name> failed` with the error

Both replies go in one thread. No client data means no DM (debug log only), which
is what a scheduled cron run or a plain Shipit run does. Tell the user the DM
goes to their Slack and that it is sent by the job itself, so it only arrives
once the pod starts.

## 5. Follow up

Report the k8s job name and args. To check the result use `trax-k8s-access`
(pod/job state) or the `trax-loggly` skill in theGarage (`~/dev/theGarage/.agents/skills/`) (filter `job_id;<k8s job name>`).
