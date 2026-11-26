---
name: trax-functional-tests
description: >-
  Playbook for writing and running functional tests in theGarage (Docker-backed
  pytest tests that use the seeder): getting Docker and the DB images ready,
  the run command, the anatomy of a seeded test, how to seed MySQL, Mongo,
  Postgres, Redis, Bigtable, S3/GCS buckets, SQS/SNS queues, and the failures
  that waste time. Use whenever a task says "functional test", "test_functional",
  "@seed", "seed data", "run the tests in Docker", "the CI test fails but passes
  for me", "Duplicate entry in a seed", or adds or changes a *.sql / data_*.py
  seed. Do not skip functional tests because they are slow to set up; follow this.
---

# Functional tests in theGarage

A functional test is a `test_functional_*.py` file whose class extends
`TestFunctionalCase` (`Trax/Apps/Core/Testing/BaseCase.py`). The pytest plugin
`Trax/pytest_garage_plugin.py` starts Docker containers (Mongo, Redis, one MySQL
per project name, Postgres on demand), loads the seed files into them, and kills
the MySQL containers after each test. A cold first run takes a few minutes; a
warm single-file run takes 20 to 60 seconds.

## 1. Preflight (run once per session)

```bash
bash .claude/skills/trax-functional-tests/preflight.sh
```

It starts Docker Desktop if the daemon is down, logs in to `us.gcr.io` with a
short-lived gcloud token, and pulls the DB image pinned in
`Trax/Utils/Environments/mysql_docker_tag.py`. It prints the newest published
tag, because CI can run against a newer schema than the pinned one.

What the plugin pulls by itself at session start (`pull_test_images`): the Mongo,
Redis and Postgres images from `us.gcr.io/trax-retail/garage` and the ECR
`garage` repo (ECR login uses your AWS credentials), and the DB image. Stale
local images are not the usual problem; an unreachable registry or an expired
login is. The GCR login lasts about an hour, so rerun the script after a break.

Requirements: VPN connected, `gcloud auth login` done, `aws sts get-caller-identity`
working, `gcloud components` has `beta` and `bigtable` (only for Bigtable tests).

## 2. Running tests

```bash
conda run --no-capture-output -n garage38ai python -m pytest path/to/test_functional_x.py --verbose            # one file
conda run --no-capture-output -n garage38ai python -m pytest path/to/test_functional_x.py -k name --verbose    # one test
```

`--no-capture-output` makes the output stream while pytest runs, and `--verbose` prints one line per test
(`path::test PASSED`) instead of dots. Use both, always (see "Watching a long run").

Rules that each cost time before they were written down:

- Run from the repo or worktree root with `python -m pytest`. Running a service's
  script directly serves the installed `Trax`, not your edits.
- Never pass `-p no:cacheprovider`. The plugin reads `config.cache`, and the run
  dies in setup with `AttributeError: 'Config' object has no attribute 'cache'`.
- One pytest session at a time. Sessions share the `trax_test` Docker network and
  fixed container IPs.
- Plain `conda run` holds everything pytest prints until pytest exits, so a long
  run looks frozen. Always pass `--no-capture-output` (measured: with a test that
  sleeps 2 seconds, plain `conda run` showed 0 lines after 7 seconds and all 5
  lines only at the end; with the flag it showed 2 lines after 7 seconds).
- Use `--verbose`, never the short `-v`. The garage argument parser has a
  `-vsn/--vault_system_name` option, and `-v` ends the run with exit 1 and
  `argument -vsn/--vault_system_name: expected one argument`. `--verbose`,
  `--verbosity=1` and `PYTEST_ADDOPTS=-v` all work. `-q` prints one dot per test, and
  `-rA` lists the tests only at the end, so neither shows which test is running.
- `python -u` is not needed for pytest (it flushes each line itself). It is needed
  for your own scripts that print to a log file: without it Python holds the output
  in a block buffer even with `--no-capture-output`.
- Skip Docker functional tests when the daemon is down. Without it they hang.
- `failed login attempt: Command 'gcloud docker -a'` in the log is harmless.
- On Apple silicon the MySQL image is amd64 and runs emulated (a platform warning
  appears); that is normal, only slower.

## Watching a long run

A cold run takes minutes, and a failure is useful the moment it happens. Run pytest
in the background into a log, and attach a Monitor that tails the log and reports
the lines you would act on:

```bash
conda run --no-capture-output -n garage38ai python -m pytest <files> --verbose --no-header > $SCRATCH/run.log 2>&1 &
```

```bash
tail -n +1 -F $SCRATCH/run.log | grep -E --line-buffered " (PASSED|FAILED|ERROR|SKIPPED)|^(FAILED|ERROR) |Traceback|error:|passed|failed|no tests ran"
```

- The grep must cover every way the run can end, not only the passes. An
  `error:` line (a bad flag) and `Traceback` (a crash in setup) would otherwise look like silence.
- During startup the plugin prints the raw image pull stream as `b'...'` lines.
  They stream too and show the pull is progressing; filter them out of anything you grep with `grep -v "^b'"`.
- Do not poll with `sleep`. The Monitor delivers each line as it appears.

## 3. Anatomy of a seeded test

Three files next to each other:

```
Trax/Some/Area/Tests/
  conftest.py                      # often empty or per-area fixtures
  data_functional_thing.py         # BaseSeedData subclass: one dict per seed
  thing.sql                        # the SQL a dict points at
  test_functional_thing.py         # the test
```

```python
# data_functional_thing.py
from Trax.Data.Testing.Resources import BaseSeedData, DATA_TYPE, FILES_RELATIVE_PATH
from Trax.Data.Testing.TestProjects import TestProjectsNames
from Trax.Utils.Environments.DockerGlobal import PROJECT_NAME


class DataThing(BaseSeedData):
    products = {
        DATA_TYPE: BaseSeedData.MYSQL,
        FILES_RELATIVE_PATH: ['products.sql'],          # relative to the test file's folder
        PROJECT_NAME: TestProjectsNames.TEST_PROJECT_1}
```

```python
# test_functional_thing.py
from Trax.Apps.Core.Testing.BaseCase import TestFunctionalCase
from Trax.Data.Testing.SeedNew import seed


class TestThing(TestFunctionalCase):
    @seed(['products'], DataThing)          # names of the dicts to load, in order
    def test_it(self):
        ...
```

`@seed([...], DataClass)` is shorthand for the `seeder_fixture` plus a `seed`
marker. The `seeder_docs` fixture groups the dicts by `DATA_TYPE`, and
`seeder_fixture` then runs the fixture named after each type (`mysql`, `mongo`,
`s3`, `sqs`, `sns`, `postgres`, `cloud_to_local_storage`) before the test body.
Under pytest the MySQL load goes through `upload_sql_file` and
`initialize_project_data` in `Trax/pytest_garage_plugin.py`; `Seeder.import_mysql_files`
in `Trax/Data/Testing/SeedNew.py` belongs to the non-pytest path, so a change to
shared seeding behavior belongs in the plugin. A seed with no name in the list is
not loaded. The MySQL fixture also needs
Mongo, because it writes the project's `rds_name` (the container IP) into the
`projects_project` document.

## 4. Seed types

| Store | How to seed | Notes |
| --- | --- | --- |
| MySQL | `DATA_TYPE: BaseSeedData.MYSQL`, `FILES_RELATIVE_PATH: ['a.sql', 'b.sql.gz']`, `PROJECT_NAME` | One fresh container per project name per test, files load in list order, `.sql.gz` is gunzipped, multi-statement files work. Qualify tables (`static_new.product`) or start the file with `use db;`. |
| Postgres | same with `BaseSeedData.POSTGRES` | Container starts on demand. |
| Mongo | `DATA_TYPE: BaseSeedData.MONGO`, `DATABASE_NAME`, `COLLECTION_NAME`, then `DATA` (dict or list of dicts) or `FILES_RELATIVE_PATH` (JSON files), optional `INDEX_KEY` | One shared Mongo container for the whole session; the `functional_test` fixture gives every test its own `MONGO_DB_PREFIX` and cleans up. Insert errors are logged, not raised. |
| S3 / GCS bucket | `DATA_TYPE: BaseSeedData.S3`, `BUCKET_NAME`, `REGION`, `FILE_PATH`, `FILE_NAME`, `LOCAL_FILE_PATH` (absolute path of the file to upload), optional `HEADERS`, `METADATA`, `CLOUD` | Uploaded through `StorageFactory` into the mock/local connector, removed after the test. Use `FAKE_BUCKET` and `FAKE_REGION` from `Resources.py`. Example: `Trax/Algo/Digitization/ShelfPrior/Test/data_functional_shelf_prior_builder.py`. |
| Cloud files into local cache | `BaseSeedData.CLOUD_TO_LOCAL_STORAGE` | Needs real AWS access; avoid in new tests. |
| SQS | `BaseSeedData.SQS`, `REGION`, `NAME`, `DATA`, optional `RAW` | Enqueues one message through `QueueFactory`. Queue names get a per-test `QUEUE_PREFIX`; queues are cleaned after the test. |
| SNS | `BaseSeedData.SNS`, `NAME`, `QUEUE_LIST` | Subscribes the listed queues to the topic. |
| Redis | No seed type. Fixture `redis_container` (session scope) starts the container and `TRAX_REDIS_DB` isolates each xdist worker. Write through `CacheFactory` or `Redis(host=DOCKER_STATIC_IPS[DOCKER_TYPES.REDIS][Config.TEST], db=os.environ.get('TRAX_REDIS_DB', 0))` in `set_up`. | `TestFunctionalCase` flushes the Redis DB in teardown, and the seeder flushes it after each seeded test. |
| Bigtable | No seed type. Extend `BigTableFunctionalCase` (starts `BigTableEmulator`, patches `ServicesInternalDatabase` to the emulator) and write rows in the test, for example `self.internal_services_db_instance.set_value(namespace, entity, id, value)`. | The plugin starts `gcloud beta emulators bigtable start` for every session (autouse), so `gcloud` with the `bigtable` component must be installed. Example: `Trax/Cloud/Providers/GCP/Connector/BigDataTests/Tests/test_functional_BigTable.py`. |
| AWS vs GCP variants | Extend `TestFunctionalCloudCase`; the `cloud` fixture parametrizes the test over AWS and GCP with mocked storage, queue and topic connectors. | Use `@pytest.mark.required_clouds(['AWS'])` to limit. |

Mix types freely in one `@seed([...])` list; for example
`@seed(['project_doc', 'products', 'config_in_bucket', 'input_message'], Data)`.

## 5. Seed rules that prevent the usual failures

- **Never hard-code product pk 1 or 2.** The test DB image carries two system
  products (`Unrecognized` and `New Item`, uuids `00000000-0000-4000-8000-000000000001`
  and `...0002`, from traxdatabase `Schema/20261117_01_add_new_product_objects.sql`)
  that take those pks. Seed products from pk 1000 up. They are also type `Other`
  with brand and category 0, so a lookup of "the Other product" can return pk 1
  instead of your seed; production code skips them by uuid.
- The same applies to any table the DB image pre-fills. When a seed fails with
  `Duplicate entry 'N' for key 'table.PRIMARY'`, list the image's rows first:
  start a container and `select * from <table>`, or read the newest traxdatabase
  `Schema/*.sql` migrations.
- **MySQL errors surface differently per runner.** The Python 3 suite loads
  through pymysql and raises `IntegrityError` in fixture setup. The `Old 2.7`
  suite runs `mysql -f`, logs the error and carries on, so the test fails later
  on a missing row. Read the captured stderr for `ERROR 1062` before debugging
  an assertion that finds no data.
- Mongo seed failures are only logged (`Import document ... into mongo failed`).
  An empty collection in a test usually means that line is in the log.
- Keep seeds minimal: only the rows the assertions need, parametrize instead of
  copying a test, and no docstring essays.
- Test the contract (Python and API output). Do not assert on HTML, CSS or JS
  strings.
- Per-area `conftest.py` can exclude a file from a Python version with
  `collect_ignore`; `Trax/Data/Accuracy/Tests/conftest.py` runs its functional
  test only under the 2.7 job.

## 6. Local environment limits

- Local env `garage38ai` is Python 3.8 with pandas 1.5.3. CI runs `Garage Build / 3.7`,
  `3.8`, `Old 2.7` and others. There is no local 3.7 env.
- 17 PostRecognitionEngine functional tests fail locally and on current master for
  that reason (`KeyError: "['promotion_price'] not in index"` from
  `Trax/Algo/Calculations/Core/Utils.py` `get_empty_values`): 5 in
  `test_functional_general_empty.py`, 11 in `test_functional_vanilla.py` (all the
  `face_count`, `bundle_products` and `tagged_column` tests), and
  `test_functional_pre_handler.py::test_change_the_empty_matched_to_the_private_label`.
  Do not chase them; confirm a suspect failure also fails on a clean checkout of
  master before blaming your change.
- Unit tests of the same service also have 19 local failures on master.

## 7. Checking a change against a newer DB image

CI runs the pinned tag. A pending DB change (a traxdatabase PR) shows up only
after a new tag is published and pinned. To test early:

```bash
gcloud container images list-tags us.gcr.io/trax-retail/traxdatabase/db --limit 5
docker pull us.gcr.io/trax-retail/traxdatabase/db:<newer tag>
echo "MYSQL_DOCKER_TAG = '<newer tag>'" > Trax/Utils/Environments/mysql_docker_tag.py   # do not commit
# run the tests, then:
git checkout Trax/Utils/Environments/mysql_docker_tag.py
```

To prove a fix, run the failing test on a clean master checkout with the same
image (it must fail the same way), then on the fix branch (it must pass). A
worktree per branch (`git worktree add`) keeps both checkouts available.

## 8. Reading CI results

Failed tests for a Jenkins PR build, through the logged-in browser session:
`https://jenkins-k8s.trax-cloud.com/blue/rest/organizations/jenkins/pipelines/garage/branches/PR-<n>/runs/<run>/tests/?status=FAILED&limit=20`
returns each failure's `errorDetails` and `errorStackTrace` as JSON. Without
auth, `curl` gets 403. `gh pr checks <n>` shows only the status (`This commit
cannot be built` means the checkout failed and no tests ran).

## 9. Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| `Cannot connect to the Docker daemon` | Docker Desktop is closed | `open -a Docker`, or run `preflight.sh` |
| `Unauthenticated request ... us.gcr.io` on pull | No registry login | `preflight.sh` (token login); `gcloud auth login` if that fails |
| Pull timeouts or hangs | VPN down | Reconnect, rerun preflight |
| `Config object has no attribute 'cache'` | `-p no:cacheprovider` | Remove the flag |
| `Duplicate entry '1' for key 'product.PRIMARY'` | Seed collides with a pre-filled row | Section 5 |
| Test passes locally, fails in CI | Python 3.7 vs 3.8, or a newer DB image | Sections 6 and 7 |
| Test finds no rows but asserts on them | Silent seed error | Search captured stderr for `ERROR 1062` or `into mongo failed` |
| Everything errors in setup after an aborted run | Leftover containers or IPs | `docker rm -f $(docker ps -aq --filter network=trax_test)` |
| Run seems frozen, empty log | `conda run` without `--no-capture-output` | Rerun with `--no-capture-output --verbose` and watch the log |
| `argument -vsn/--vault_system_name: expected one argument` | `-v` was passed | Use `--verbose` |
