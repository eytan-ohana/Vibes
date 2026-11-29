"""Execute a Simon job on demand and get Slack DMs from the job wrapper.

Usage (kwargs, edit in the call; no CLI args):
    PYTHONPATH=<checkout> conda run -n garage38ai --no-capture-output python -c \
      "import runpy; runpy.run_path('.claude/skills/trax-run-deployed-job/scripts/run_job.py')['run_job'](
           system='SendCropsToCollageJob', job_definition='Simon_SendCropsToCollageJobcpgod',
           args='--application cpgod --date 20261119 --project odpernodricardtr --threshold 1.0 --force_send false',
           email='<your email>')" < /dev/null
"""
from Trax.Cloud.Services.Connector.Logger import LoggerInitializer
from Trax.Cloud.Services.Connector.Slack import Slackbot
from Trax.Cloud.Utils import create_job_instance, execute_job, get_job_names
from Trax.Utils.Conf.Configuration import Config


def list_job_definitions(system):
    return get_job_names(system)


def run_job(system, job_definition, args, email, env=Config.PROD, cloud=Config.AWS):
    """Start the job on k8s. Returns the k8s job name. `email` receives the wrapper's Slack DMs."""
    LoggerInitializer.init('Simon')
    job = create_job_instance(system)
    # Wrapper.py only reads 'email' from the client data; the user id lookup is best effort.
    client_data = Slackbot.get_slack_client_data_by_email(email) or {'email': email}
    k8s_job = execute_job(job_definition, cloud, env, job.get_namespace(), args,
                          is_gpu=job.is_gpu_cluster(), client_data=client_data)
    print(f'STARTED {k8s_job} ({cloud}/{env}) args={args!r}')
    return k8s_job
