# Headwind MDM (community edition) on its official image: Tomcat 9, JDK 11, aapt, psql.
FROM headwindmdm/hmdm:0.1.9

# The official image downloads the server on every new container. Here both files are
# fetched once, at build time, and checked against the versions this template was tested with.
# upgrade: github h-mdm/hmdm-server
ARG HMDM_VERSION=5.41.5
# upgrade: skip (the launcher version h-mdm.com/hmdm-update-os.manifest.json lists for it)
ARG LAUNCHER_VERSION=6.43
ARG HMDM_SHA256=534e9f56a7423917533536baa1e61aecfe49193198f6e758daacd80fb30c0c3c
ARG LAUNCHER_SHA256=bf79a9d68bbc270ffcb2aa0c2164b817b953b11b99b274d35f5bf505e195a137

COPY railway/ /opt/railway/

RUN set -eu; \
    mkdir -p /opt/railway/files /opt/railway/webapp; \
    base=https://h-mdm.com/files; \
    get() { wget -q --tries=4 --timeout=60 -O "$2" "$base/$1"; echo "$3  $2" | sha256sum -c -; }; \
    get "hmdm-$HMDM_VERSION-os.war" "/opt/railway/webapp/hmdm-$HMDM_VERSION-os.war" "$HMDM_SHA256"; \
    get "hmdm-$LAUNCHER_VERSION-os.apk" "/opt/railway/files/hmdm-$LAUNCHER_VERSION-os.apk" "$LAUNCHER_SHA256"; \
    get pager-1.02.apk /opt/railway/files/pager-1.02.apk 0dcf100fae71e8382d390120edf0541ac3b90953af2b584c047f99f5788e1d20; \
    get phoneproxy-1.02.apk /opt/railway/files/phoneproxy-1.02.apk 8d184b5f5b4669acff744a0ece758229f8986939239c5df0db1eab190247a98f; \
    get LauncherRestarter-1.04.apk /opt/railway/files/LauncherRestarter-1.04.apk 2eea565214643faa8c31053a0f6e3a62bc41f100dc4e1900505ee73d6ce43dcf; \
    echo "$HMDM_VERSION" > /opt/railway/webapp/version; \
    echo "$LAUNCHER_VERSION" > /opt/railway/files.version; \
    mkdir -p /usr/local/tomcat/webapps/ROOT; \
    (cd /usr/local/tomcat/webapps/ROOT && jar xf "/opt/railway/webapp/hmdm-$HMDM_VERSION-os.war"); \
    rm "/opt/railway/webapp/hmdm-$HMDM_VERSION-os.war"; \
    javac --release 11 -d /opt/railway /opt/railway/Notice.java; \
    mkdir -p /usr/local/tomcat/conf/Catalina/localhost; \
    cp /opt/railway/server.xml /opt/railway/logging.properties /usr/local/tomcat/conf/; \
    cp /opt/hmdm/templates/conf/log4j_template.xml /usr/local/tomcat/conf/log4j-hmdm.xml; \
    sed -i 's|securerandom.source=file:/dev/random|securerandom.source=file:/dev/urandom|' /opt/java/openjdk/conf/security/java.security; \
    chmod 0755 /opt/railway/entrypoint.sh; bash -n /opt/railway/entrypoint.sh; \
    /opt/railway/entrypoint.sh check-defaults; \
    useradd --system --uid 1000 --home-dir /data --shell /usr/sbin/nologin hmdm; \
    chown -R hmdm /usr/local/tomcat/webapps /usr/local/tomcat/work /usr/local/tomcat/temp /usr/local/tomcat/logs

# Tomcat behind Railway's edge: plain HTTP inside, HTTPS outside. No certificates, no port 8443.
ENV PORT=8080
EXPOSE 8080
ENTRYPOINT ["/opt/railway/entrypoint.sh"]
CMD []
