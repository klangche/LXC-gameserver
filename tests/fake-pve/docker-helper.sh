#!/bin/bash
# Stands in for community-scripts ct/docker.sh: records the variables it got, "creates" the CT and
# installs its own /usr/bin/update like the real helper does.
env | grep '^var_' | sort > /var/log/fake-helper.env
touch /run/fake-ct-created
# Like the real helper's menu, the CT ID and hostname can differ from what was suggested (FAKE_CT_ID).
CT_ID="${FAKE_CT_ID:-$var_ctid}"
printf '%s        running                 %s\n' "$CT_ID" "$var_hostname" >> /run/fake-ct-list
printf '#!/usr/bin/env bash\n# Community-Scripts update entrypoint (generated - do not edit by hand).\necho community-scripts updater\n' > /usr/bin/update
chmod +x /usr/bin/update
