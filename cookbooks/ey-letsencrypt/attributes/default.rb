# Certbot runs from its own virtualenv so it never mixes with the stack image's
# system Python packages (ai-eng-maintenance#757). The five pinned packages are
# in files/default/certbot-constraints.txt; certbot_version must match it.
default["letsencrypt"]["venv"] = "/opt/certbot"
default["letsencrypt"]["certbot_version"] = "3.0.1"
default["letsencrypt"]["pip_version"] = "24.3.1"
