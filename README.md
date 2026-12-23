# Deploy and Host Headwind MDM on Railway

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/deploy/headwind-mdm?referralCode=sLjDXb&utm_medium=integration&utm_source=button&utm_campaign=headwind-mdm)

[Headwind MDM](https://github.com/h-mdm/hmdm-server) is an open-source mobile device management (MDM) server for Android phones and tablets. You enrol a device by scanning a QR code, then decide from a web panel which apps it has, what the home screen shows, whether it is locked to one app, and which settings its user may change. This template runs the community edition on the project's official image with Postgres, and replaces the default admin password before the server is reachable.

## About Hosting Headwind MDM

- **No admin / admin.** Headwind MDM creates the account `admin` with the password `admin` on a new database. Here the first start happens on an internal address only: the password becomes the generated `ADMIN_PASSWORD`, and only then does the server answer on your domain.
- **Published sample values replaced.** The sample configurations ship with a device password (`12345678`), two enrolment QR keys and a device number (`h0001`) that are the same on every install. Each gets a random value of its own.
- **Push over HTTPS.** Railway's domains carry HTTP, not MQTT, so the sample configurations use Headwind's "HTTP polling" push mode: a changed configuration reaches a waiting device in under a second, with no extra port.
- **Two services with their data on volumes.** Headwind MDM (your uploaded apps, icons and files) and Postgres. The Android agent is served from your own server.
- **A clear page instead of a crash loop.** If a setting is missing, Postgres refuses the password or there is no volume, the domain shows a page that says what to fix.

## Common Use Cases

- Company phones and tablets with a fixed set of apps, installed and updated remotely
- Kiosks, digital signs, menu boards and point-of-sale tablets locked to one app
- Rugged scanners for warehouses, couriers and field teams
- School or shop-floor tablets with a simple home screen and blocked settings
- Rolling out your own in-house Android app without Google Play

## Dependencies for Headwind MDM Hosting

- Postgres (included)
- Android devices you can factory-reset: full control needs enrolment by QR code during the first setup

### Deployment Dependencies

- [Headwind MDM on GitHub](https://github.com/h-mdm/hmdm-server)
- [Headwind MDM quick start](https://h-mdm.com/quick-start/)
- [Template source on GitHub](https://github.com/two-workspaces/headwind-mdm)

### Implementation Details

**Sign in.** Wait for the first deploy (one to two minutes: the server starts twice), open the Headwind MDM service's domain and sign in as `admin` with `ADMIN_PASSWORD` from its **Variables** tab. You can change the password in the panel. Lost it? Put a new `ADMIN_PASSWORD` (12+ characters) in the variables and redeploy.

**Choose your address first.** Devices keep the address they were enrolled with. If you want your own domain, add it to the service, set `BASE_DOMAIN` to it (no `https://`) and redeploy before you enrol the first device. Keep the Railway domain as well: the built-in apps were registered under the address of the first deploy.

**Enrol a device.** In **Devices**, add a device or use the sample one, and open its QR code. On a new or factory-reset Android device, tap the welcome screen six or seven times in the same spot, connect to Wi-Fi and scan the code. The device downloads the agent from your server, becomes managed and appears in the list as green.

**Leaving kiosk mode on a device** asks for the configuration's administrator password. It is random here: see **Configurations → Common settings**.

**Push messages.** For a configuration you create from scratch, choose **HTTP polling** as the push option. MQTT is off: the Android agent looks for it on port 31000 of your domain, which Railway doesn't offer.

**What strangers can reach.** Devices talk to the server without signing in, as upstream designed it: whoever knows a device number can read that device's configuration, so use numbers that can't be guessed, and don't put secrets into a configuration. App files are public to those who know their address. Uploads "from a device" are signed only with a secret that every copy of the agent contains, so this template closes that endpoint; `ALLOW_DEVICE_UPLOADS=true` opens it. To limit the panel to your office or VPN, set `UI_ALLOWED_ADDRESS` to a comma-separated list of addresses or networks (`203.0.113.7,198.51.100.0/24`); `DEVICE_ALLOWED_ADDRESS` does the same for devices.

**Memory.** Measured on Railway: Headwind MDM uses about 0.3 GB at rest and Postgres under 0.1 GB. On the Free plan (0.5 GB per service) the template starts Java with leaner settings: 0.18 GB at rest and 0.25 GB with 40 devices syncing at once and 20 waiting for push messages, all answered, though more slowly. `HEAP_MB` overrides the Java heap size.

**Email.** Password recovery by email needs `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM` and `SMTP_STARTTLS=1` (or `SMTP_SSL=1`). Railway opens outbound SMTP on the Pro plan only.

**Upgrades.** The template pins a server release. Each new one is tested and pushed to the template's repository, and Railway offers it to your deploys as an update. **Check for updates** in the panel works too: it saves the new server on the volume, and the next restart of the service runs it. The template always starts the newer of the two, so your database never meets an older server. The Android agent is updated from the panel.

**Community edition.** Headwind also sells Premium and Enterprise editions with more features, such as remote control and location tracking. This template runs the free, open-source edition.

## Why Deploy Headwind MDM on Railway?

Railway is a singular platform to deploy your infrastructure stack. Railway will host your infrastructure so you don't have to deal with configuration, while allowing you to vertically and horizontally scale it.

By deploying Headwind MDM on Railway, you are one step closer to supporting a complete full-stack application with minimal burden. Host your servers, databases, AI agents, and more on Railway.

---

Headwind MDM is a product of Headwind Solutions LLC; this is an independent community template, not an official Headwind product. Headwind MDM's community edition is licensed under Apache-2.0; the template's own files are MIT.
