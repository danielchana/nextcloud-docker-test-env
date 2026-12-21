
# disable apps
php occ app:disable firstrunwizard
php occ app:disable password_policy
php occ app:disable photos
php occ app:disable survey_client

# enable apps
php occ app:enable notify_push

# per-instance settings: the instance answers at https://<instance>.<domain>
# INSTANCE_NAME is the "docker compose -p" project name (set in nextcloud.yml)
# NC_DOMAIN comes from nextcloud.env
if [ -n "$INSTANCE_NAME" ] && [ -n "$NC_DOMAIN" ]; then
    php occ config:app:set theming name --value="$INSTANCE_NAME"
    php occ config:system:set overwrite.cli.url --value="https://$INSTANCE_NAME.$NC_DOMAIN"
    # same setting "occ notify_push:setup" saves; set directly because the
    # web server is not running yet while this hook runs
    php occ config:app:set notify_push base_endpoint --value="https://$INSTANCE_NAME.$NC_DOMAIN/push"
else
    echo "INSTANCE_NAME or NC_DOMAIN is not set: skipping per-instance settings"
fi

# change skeletion
mkdir -p /var/www/html/data/skeleton/Documents
php occ config:system:set skeletondirectory --value="data/skeleton"

# performance
php occ config:system:set dbpersistent --value="true"

# logging
php occ config:system:set logtimezone --value='Europe/Berlin'

# configure email
# see nextcloud.env file

# others
php occ config:system:set default_phone_region --value="FR"
php occ config:system:set activity_use_cached_mountpoints --value="true"
php occ config:system:set sort_groups_by_name --value='true'
php occ config:system:set allow_user_to_change_display_name --value='false'

# domains, proxies, etc.
# see nextcloud.env file

# allow federation with local instances
php occ config:system:set allow_local_remote_servers --value='true'

# post-install
php occ maintenance:repair --include-expensive
php occ db:add-missing-indices





for username in alice bob charlie david eve #francis georgina helene iori jeanne karola laura maxence nicole oriane pauline quentin romane sandra tomaso ulia victor william xavier yaya zeno
do 
    export OC_PASS=$username
    # POSIX sh (the hook runs under sh, where ${var^} is a "Bad substitution"): "alice" -> "Alice A"
    displayName="$(echo "$username" | awk '{i=toupper(substr($0, 1, 1)); print i substr($0, 2) " " i}')"
    php occ user:add --password-from-env --display-name="$displayName" $username
done