# letsencrypt = node["letsencrypt"]

# Certbot lives in a virtualenv with pinned versions (ai-eng-maintenance#757).
# An unpinned system-wide `pip3 install certbot` resolves acme 3.0.1 against a
# pyOpenSSL it cannot import, or against the image's apt pyOpenSSL, and Chef fails.
venv = node["letsencrypt"]["venv"]
certbot = "#{venv}/bin/certbot"
certbot_version = node["letsencrypt"]["certbot_version"]
constraints = "#{venv}-constraints.txt"
pip = "#{venv}/bin/pip install --disable-pip-version-check -c #{constraints}"

package "python3-venv" do
  action :install
end

cookbook_file constraints do
  source "certbot-constraints.txt"
  owner "root"
  group "root"
  mode "0644"
end

execute "create certbot virtualenv" do
  command "python3 -m venv #{venv} && #{venv}/bin/pip install --disable-pip-version-check pip==#{node["letsencrypt"]["pip_version"]}"
  not_if { ::File.exist?("#{venv}/bin/pip") }
end

# Re-runs whenever the constraints file changes, so a version bump is a one-line change.
execute "install certbot" do
  command "#{pip} certbot acme josepy pyOpenSSL cryptography && sha256sum #{constraints} > #{venv}/.constraints.sha256"
  not_if "sha256sum --check --status #{venv}/.constraints.sha256"
end

md = fetch_env_var(node, "EY_LE_DOMAINS").split[0] #= fetch_env_var(node, 'EY_LE_MAIN_DOMAIN').downcase
domain = fetch_env_var(node, "EY_LE_DOMAINS").nil? || fetch_env_var(node, "EY_LE_DOMAINS").gsub(" ", " -d ").downcase
app = fetch_env_var(node, "EY_LE_MAIN_APP_NAME") || node["dna"]["applications"].keys.first
wc = fetch_env_var(node, "EY_LE_USE_WILDCARD") || false
type = fetch_env_var(node, "EY_LE_DNS_TYPE") || ""

Chef::Log.info "LetsEncrypt Widlcard: #{wc}"

if Dir.exist?("/data/#{app}/current") && ["solo", "app_master"].include?(node["dna"]["instance_role"])

  service "haproxy" do
    action :start
    only_if { ::File.exist?("/etc/init.d/haproxy") }
  end

  service "nginx" do
    action :restart
    only_if "lsof -n -i :80 -i :443 | grep LISTEN | grep nginx"
  end

  if wc

    execute "Install plugin for certbot" do
      command "#{pip} certbot-dns-#{type}==#{certbot_version}"
      not_if "#{venv}/bin/pip freeze --disable-pip-version-check | grep -qix certbot-dns-#{type}==#{certbot_version}"
    end

    managed_template "/opt/.letsencrypt-secrets" do
      mode "0700"
      source "letsencrypt.secrets.erb"
      variables(
        data: fetch_env_var(node, "EY_LE_DNS_AUTH_INFO")
      )
    end

    dns_type = case type
               when /route53/
                 ""
               else
                 "--dns-#{type}-credentials /opt/.letsencrypt-secrets"
               end

    execute "Issue certiciate initially" do
      command ". /data/#{app}/shared/config/env.cloud && #{certbot} certonly --dns-#{type} #{dns_type} -d #{domain} --non-interactive --agree-tos --register-unsafely-without-email"
      not_if { ::File.exist?("/etc/letsencrypt/live/#{md}/privkey.pem") }
    end

  end

  unless wc

    execute "issue certificate" do
      command "#{certbot} certonly --noninteractive --agree-tos --register-unsafely-without-email -d #{domain} --webroot -w /data/#{app}/current/public/"
      not_if { ::Dir.exist?("/etc/letsencrypt/live/#{md}/") }
    end
  end

  managed_template "/engineyard/bin/copycerts.sh" do
    owner "root"
    group "root"
    mode "0700"
    source "copycerts.sh.erb"
    variables(
      app_name: app,
      certbot: certbot,
      instances: (node.cluster - node.db_slaves - node.db_master - node.util_servers).join(" "),
      md: md
    )
  end

  managed_template "/engineyard/bin/check_le.sh" do
    owner "deploy"
    group "deploy"
    mode "0700"
    source "check_le.sh.erb"
    variables(
    md: md
  )
  end
  #  execute "update collectd" do
  #    command 'sed -i \'81 i \ \ Exec \"deploy\" \"/engineyard/bin/check_le.sh\"\' /etc/engineyard/collectd.conf && /etc/init.d/collectd restart'
  #  end

  execute "push certificate" do
    command "/engineyard/bin/copycerts.sh"
  end

  cron "renew certificates" do
    command "bash -c '/engineyard/bin/copycerts.sh'"
    day "1,15,29"
    hour "0"
    minute "0"
  end
end
