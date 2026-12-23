#!/bin/bash
# Railway wrapper for headwindmdm/hmdm. Replaces the image's own entrypoint, which expects
# certificates and downloads the server at run time. In order:
#   1. missing or unusable setting, no volume, too little memory -> notice page, nothing started
#   2. Postgres checked: wrong password or no answer -> notice page, retried until it answers
#   3. new database: Headwind MDM is started on 127.0.0.1 only, because it creates the account
#      admin / admin. That password is replaced by ADMIN_PASSWORD before the port opens.
#   4. the server starts as user hmdm with a heap sized to the service's memory limit
set -u
shopt -u patsub_replacement 2>/dev/null || true   # bash 5.2: keep & literal in xml()
R=/opt/railway T=/usr/local/tomcat DATA=/data
SQL_TEMPLATES=/opt/hmdm/templates/sql

# The published defaults in upstream's first-run SQL that this wrapper replaces.
QR1=6fb9c8dc81483173a0c0e9f8b2e46be1 QR2=8e6ca072ddb926a1af61578dfa9fc334
if [ "${1:-}" = check-defaults ]; then   # at build: a changed upstream file must not slip through
  for lang in en ru; do
    f=$SQL_TEMPLATES/hmdm_init.$lang.sql
    for s in "'$QR1'" "'$QR2'" "'12345678'" "'h0001'" "'mqttAlarm'" "passwordReset=true"; do
      grep -qF -- "$s" "$f" || { echo "$f no longer contains $s: review entrypoint.sh" >&2; exit 1; }
    done
  done
  exit 0
fi

log() { echo "[railway] $*"; }
NOTICE_PID=
stop_notice() { [ -n "$NOTICE_PID" ] && kill "$NOTICE_PID" 2>/dev/null && wait "$NOTICE_PID" 2>/dev/null; NOTICE_PID=; }
notice() {  # title, text; keeps serving until stop_notice
  log "$1 $2"
  printf '%s\n%s\n' "$1" "$2" > /tmp/notice.txt
  if [ -z "$NOTICE_PID" ]; then
    java -Xmx24m -Xss256k -XX:+UseSerialGC -XX:TieredStopAtLevel=1 -cp "$R" Notice "$PORT" /tmp/notice.txt & NOTICE_PID=$!
  fi
}
halt_with_notice() { notice "$1" "$2"; wait "$NOTICE_PID"; exit 1; }
CHILD=
trap 'stop_notice; [ -n "$CHILD" ] && kill "$CHILD" 2>/dev/null && wait "$CHILD" 2>/dev/null; exit 0' TERM INT

case "${PORT:-}" in ''|*[!0-9]*) PORT=8080 ;; esac

# --- 1. settings ------------------------------------------------------------------------
limit=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || echo max)
case "$limit" in ''|max) limit=8000000000 ;; esac
limit_mb=$((limit / 1000000))
[ "$limit_mb" -lt 450 ] && halt_with_notice "Headwind MDM needs more memory." \
  "This service is limited to $limit_mb MB. Raise it to 500 MB or more under Settings, Deploy, Resource Limits, then redeploy."

if [ -n "${RAILWAY_ENVIRONMENT_ID:-}" ] && [ "${RAILWAY_VOLUME_MOUNT_PATH:-}" != "$DATA" ]; then
  halt_with_notice "Headwind MDM has no volume." \
    "App files and icons are kept in $DATA. Attach a volume to this service with the mount path $DATA, then redeploy."
fi

BASE_DOMAIN=${BASE_DOMAIN:-${RAILWAY_PUBLIC_DOMAIN:-}}
BASE_DOMAIN=${BASE_DOMAIN#http://}; BASE_DOMAIN=${BASE_DOMAIN#https://}; BASE_DOMAIN=${BASE_DOMAIN%%/*}
[[ "$BASE_DOMAIN" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || halt_with_notice "BASE_DOMAIN is not a domain." \
  "Set the variable BASE_DOMAIN to the address your devices use, for example mdm.example.com, without https:// or a path. Then redeploy."

ADMIN_EMAIL=${ADMIN_EMAIL:-}
[[ -z "$ADMIN_EMAIL" || "$ADMIN_EMAIL" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+$ ]] || halt_with_notice "ADMIN_EMAIL is not an email address." \
  "Set the variable ADMIN_EMAIL to a plain address such as you@example.com, or remove it. Then redeploy."

ADMIN_PASSWORD=${ADMIN_PASSWORD:-}
[ "${#ADMIN_PASSWORD}" -ge 12 ] || halt_with_notice "ADMIN_PASSWORD is missing or too short." \
  "Set the variable ADMIN_PASSWORD to 12 characters or more, then redeploy. Headwind MDM controls whole phones, so the wrapper refuses a short one."

JWT_SECRET=${JWT_SECRET:-}
[ "${#JWT_SECRET}" -ge 32 ] || halt_with_notice "JWT_SECRET is missing or too short." \
  "Set the variable JWT_SECRET to 32 random characters or more, then redeploy. It signs API sign-ins."

for v in SQL_HOST SQL_BASE SQL_USER SQL_PASS; do
  [ -n "${!v:-}" ] || halt_with_notice "$v is not set." \
    "It tells Headwind MDM how to reach Postgres. The template fills it from the Postgres service: restore the variable, then redeploy."
done
SQL_PORT=${SQL_PORT:-5432}

# --- 2. Postgres ------------------------------------------------------------------------
export PGPASSWORD=$SQL_PASS PGCONNECT_TIMEOUT=5
db() { psql -X -q -A -t -v ON_ERROR_STOP=1 -h "$SQL_HOST" -p "$SQL_PORT" -U "$SQL_USER" -d "$SQL_BASE" "$@"; }
tries=0
until err=$(db -c 'select 1' 2>&1 >/dev/null); do
  tries=$((tries + 1))
  case "$err" in
    *"password authentication failed"*|*"does not exist"*)
      notice "Postgres refused the sign-in." \
        "Check SQL_USER, SQL_PASS and SQL_BASE on this service against the variables of the Postgres service. Headwind MDM starts by itself once they match." ;;
    *) if [ "$tries" -ge 18 ]; then
         notice "Postgres does not answer." \
           "Headwind MDM keeps trying and starts by itself once Postgres is up. Check that the Postgres service is running and that SQL_HOST points to it."
       elif [ "$tries" = 1 ]; then log "waiting for Postgres"; fi ;;
  esac
  sleep 5 & wait $!
done

# --- 3. files, settings -----------------------------------------------------------------
mkdir -p "$DATA/files" "$DATA/plugins" "$DATA/webapp" "$DATA/emails"
[ -d "$DATA/emails/en" ] || cp -r /opt/hmdm/templates/emails/. "$DATA/emails/"

# "Check for updates" in the panel saves a newer server on the volume. Run the newer of the
# two, so a redeploy never puts an older server in front of a migrated database.
manifest=$DATA/files/hmdm_web_update_manifest.txt
if [ -f "$manifest" ]; then
  war=$(head -n1 "$manifest")
  if [[ "$war" == "$DATA"/files/hmdm-*.war && -f "$war" ]]; then mv -f "$war" "$DATA/webapp/"; fi
  rm -f "$manifest"
fi
version_of() { basename "$1" | sed -E 's/^hmdm-([0-9.]+)-.*/\1/'; }
running=$(cat "$R/webapp/version")
for war in "$DATA"/webapp/hmdm-*.war; do
  [ -f "$war" ] || continue
  v=$(version_of "$war")
  if [ "$v" != "$running" ] && [ "$(printf '%s\n%s\n' "$v" "$running" | sort -V | tail -n1)" = "$v" ] \
     && (cd "$T" && jar tf "$war" >/dev/null 2>&1); then
    log "using the server $v saved by the panel's updater (this image has $running)"
    rm -rf "$T/webapps/ROOT" "$T/webapps/ROOT.war"
    cp "$war" "$T/webapps/ROOT.war"; running=$v
  else
    log "removing the saved server $v: this image is as new, or the file is damaged"; rm -f "$war"
  fi
done

xml() { local s=$1; s=${s//&/&amp;}; s=${s//</&lt;}; s=${s//>/&gt;}; s=${s//\"/&quot;}; printf '%s' "$s"; }
param() { [ -z "$2" ] || printf '  <Parameter name="%s" value="%s"/>\n' "$1" "$(xml "$2")"; }
{
  echo '<?xml version="1.0" encoding="UTF-8"?>'
  echo '<Context>'
  echo '  <CookieProcessor sameSiteCookies="lax"/>'
  param JDBC.driver org.postgresql.Driver
  param JDBC.url "jdbc:postgresql://$SQL_HOST:$SQL_PORT/$SQL_BASE"
  param JDBC.username "$SQL_USER"
  param JDBC.password "$SQL_PASS"
  param base.directory "$DATA"
  param files.directory "$DATA/files"
  param plugins.files.directory "$DATA/plugins"
  param base.url "https://$BASE_DOMAIN"
  param usage.scenario private
  param secure.enrollment "${SECURE_ENROLLMENT:-0}"
  param hash.secret "${SHARED_SECRET:-changeme-C3z9vi54}"
  param plugin.devicelog.persistence.config.class com.hmdm.plugins.devicelog.persistence.postgres.DeviceLogPostgresPersistenceConfiguration
  param role.orgadmin.id 2
  param initialization.completion.signal.file /tmp/hmdm-ready
  param log4j.config "file://$T/conf/log4j-hmdm.xml"
  param aapt.command aapt
  param device.fast.search.chars 5
  param jwt.secretkey "$JWT_SECRET"
  param polling.timeout 60
  param device.allowed.address "${DEVICE_ALLOWED_ADDRESS:-}"
  param ui.allowed.address "${UI_ALLOWED_ADDRESS:-}"
  for n in host port ssl starttls username password from ssl.protocols; do
    v="SMTP_$(printf %s "$n" | tr a-z. A-Z_)"; param "smtp.$n" "${!v:-}"
  done
  param email.recovery.subj "$DATA/emails/en/recovery_subj.txt"
  param email.recovery.body "$DATA/emails/en/recovery_body.txt"
  param sql.init.script.path /tmp/init.sql
  echo '</Context>'
} > "$T/conf/Catalina/localhost/ROOT.xml"

# Two endpoints a stranger can reach without signing in, closed unless asked for:
#  - app uploads "from a device" are signed only with the secret every copy of the Android app holds
#  - usage statistics are meant for Headwind's own server
{
  case "${ALLOW_DEVICE_UPLOADS:-false}" in
    true|1|yes) ;;
    *) echo 'RewriteRule ^/+rest/+public/+applications/+upload.*$ - [F]' ;;
  esac
  echo 'RewriteRule ^/+rest/+public/+stats.*$ - [F]'
} > "$T/conf/Catalina/localhost/rewrite.config"

chown hmdm "$T/conf/Catalina/localhost/"* && chmod 600 "$T/conf/Catalina/localhost/ROOT.xml"
find "$DATA" ! -user hmdm -not -path "$DATA/lost+found*" -exec chown -h hmdm {} +

# --- 4. memory --------------------------------------------------------------------------
small=()
if   [ "$limit_mb" -le 700 ];  then   # Free plan: simpler compiled code, heap handed back early
  heap=144; small=(-XX:TieredStopAtLevel=1 -XX:MinHeapFreeRatio=10 -XX:MaxHeapFreeRatio=25)
elif [ "$limit_mb" -le 1300 ]; then heap=448
else heap=$((limit_mb / 2)); [ "$heap" -gt 1536 ] && heap=1536; fi
case "${HEAP_MB:-}" in ''|*[!0-9]*) ;; *) heap=$HEAP_MB ;; esac
export MALLOC_ARENA_MAX=2 CATALINA_PID= HOME=$DATA
JAVA_ARGS=(-Xms48m "-Xmx${heap}m" -Xss512k -XX:+UseSerialGC "${small[@]}" -XX:MaxMetaspaceSize=192m
  -XX:ReservedCodeCacheSize=64m -XX:+ExitOnOutOfMemoryError -Dfile.encoding=UTF-8
  "-Djava.util.logging.config.file=$T/conf/logging.properties"
  -Djava.util.logging.manager=org.apache.juli.ClassLoaderLogManager
  --add-opens=java.base/java.lang=ALL-UNNAMED --add-opens=java.base/java.io=ALL-UNNAMED
  --add-opens=java.base/java.util=ALL-UNNAMED
  "-Dcatalina.base=$T" "-Dcatalina.home=$T" "-Djava.io.tmpdir=$T/temp" "-Dhttp.port=$PORT"
  -cp "$T/bin/bootstrap.jar:$T/bin/tomcat-juli.jar")
as_hmdm() { exec setpriv --reuid=hmdm --regid=hmdm --clear-groups --inh-caps=-all env -u PGPASSWORD -u ADMIN_PASSWORD "$@"; }

# A server killed during a migration leaves its lock behind, and the next one would wait for
# it forever. One replica owns the volume, so no other server can hold it.
if [ "$(db -c "select to_regclass('databasechangeloglock') is not null")" = t ]; then
  db -c "update databasechangeloglock set locked=false, lockgranted=null, lockedby=null where locked"
fi

# --- 5. the admin password --------------------------------------------------------------
# Which ADMIN_PASSWORD was applied last is noted in the database itself, so a new or swapped
# database is always secured first, and changing the variable resets the password.
pw_id=$(printf 'railway:%s' "$ADMIN_PASSWORD" | sha256sum | cut -c1-64)
applied= setup=
if [ "$(db -c "select to_regclass('railway_template') is not null")" = t ]; then
  applied=$(db -c "select value from railway_template where key='admin_password'")
  setup=$(db -c "select value from railway_template where key='setup'")
fi

if [ -z "$applied" ]; then
  # A first start that is killed can leave a table whose migration was never recorded, and every
  # later start would fail on it. "setup = started" is only ever written to an empty database,
  # and the port has never been open since, so there is nothing in it to lose: begin again.
  # (Unless a dump was restored over it: more than the sample device or account means real data.)
  tables=$(db -c "select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind in ('r','p','v','m','S')")
  begin="create table railway_template (key text primary key, value text not null); insert into railway_template values ('setup', 'started');"
  if [ "$setup" = started ] && [ "$(db -c 'select (select count(*) from devices) > 1 or (select count(*) from users) > 1' 2>/dev/null)" != t ]; then
    log "the first setup was interrupted: starting it again on an empty database"
    db -c "set client_min_messages = warning; begin; drop schema public cascade; create schema public; $begin commit"
  elif [ "$tables" = 0 ]; then
    db -c "begin; $begin commit"
  fi || halt_with_notice "The database could not be prepared." \
    "The Postgres user in SQL_USER must be allowed to create tables in $SQL_BASE. The deploy logs say what Postgres answered."

  [ "${INSTALL_LANGUAGE:-en}" = ru ] && lang=ru || lang=en
  rnd() { od -An -N16 -tx1 /dev/urandom | tr -d ' \n' | cut -c1-"$1"; }
  sed -e "s|_ADMIN_EMAIL_|$ADMIN_EMAIL|g; s|_HMDM_VERSION_|$(cat $R/files.version)|g; s|_HMDM_VARIANT_|os|g" \
      -e "s|https://h-mdm.com|https://$BASE_DOMAIN|g" \
      -e "s|passwordReset=true, passwordResetToken=md5(random()::text)|passwordReset=false|" \
      -e "s|$QR1|$(rnd 32)|g; s|$QR2|$(rnd 32)|g; s|'12345678'|'$(rnd 10)'|g; s|'h0001'|'h$(rnd 6)'|g; s|'mqttAlarm'|'polling'|g" \
      "$SQL_TEMPLATES/hmdm_init.$lang.sql" > /tmp/init.sql
  chown hmdm /tmp/init.sql; chmod 600 /tmp/init.sql
  cp -n "$R"/files/*.apk "$DATA/files/"; chown hmdm "$DATA"/files/*.apk

  log "new database: first start on 127.0.0.1, to replace the default admin password"
  (as_hmdm java "${JAVA_ARGS[@]}" -Dhttp.address=127.0.0.1 org.apache.catalina.startup.Bootstrap start) & CHILD=$!
  # Tomcat opens the port only after the application has started or given up, so the first
  # answer is final: 200 means the tables exist, an error means they could not be created.
  ready=
  for _ in $(seq 300); do
    kill -0 "$CHILD" 2>/dev/null || break
    wget -q -T 5 -t 1 -O /dev/null "http://127.0.0.1:$PORT/rest/public/name"; rc=$?
    [ "$rc" = 8 ] && break
    # The sample configurations follow in the background, in one transaction
    if [ "$rc" = 0 ] && [ "$(db -c 'select count(*) > 0 from settings')" = t ]; then ready=1; break; fi
    sleep 2 & wait $!
  done
  kill "$CHILD" 2>/dev/null; wait "$CHILD" 2>/dev/null; CHILD=
  [ -n "$ready" ] || halt_with_notice "The first start did not finish." \
    "Headwind MDM could not create its tables or sample data. The deploy logs say why. Restart the service to try again."
fi

if [ "$applied" != "$pw_id" ]; then
  # The panel sends MD5(password); the server stores SHA1(MD5 + a fixed salt), upper-case hex.
  md5=$(printf %s "$ADMIN_PASSWORD" | md5sum | cut -c1-32 | tr a-f A-F)
  hash=$(printf %s "${md5}5YdSYHyg2U" | sha1sum | cut -c1-40 | tr a-f A-F)
  token=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')   # a new one ends every open session
  if ! done_rows=$(db -v hash="$hash" -v id="$pw_id" -v token="$token" 2>&1 <<'SQL'
set client_min_messages = warning;
begin;
create table if not exists railway_template (key text primary key, value text not null);
with u as (update users set password = :'hash', passwordreset = false, passwordresettoken = null, authtoken = :'token',
           lastloginfail = 0 where login = 'admin' returning 1) select count(*) from u;
insert into railway_template values ('admin_password', :'id') on conflict (key) do update set value = excluded.value;
update railway_template set value = 'done' where key = 'setup';
commit;
SQL
  ); then
    halt_with_notice "The admin password could not be set." "The port stays closed to keep the default password out of reach. The deploy logs say why: $done_rows"
  fi
  if [ "$done_rows" = 1 ]; then log "the password of 'admin' is now ADMIN_PASSWORD"
  else log "no account is called 'admin', so ADMIN_PASSWORD was not applied"; fi
fi
rm -f /tmp/init.sql

stop_notice
log "Headwind MDM $running on https://$BASE_DOMAIN, heap $heap MB of $limit_mb MB"
trap - TERM INT
as_hmdm java "${JAVA_ARGS[@]}" -Dhttp.address=:: org.apache.catalina.startup.Bootstrap start
