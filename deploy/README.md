# Flutter web

Run locally with the API address for your backend.

```sh
flutter run -d chrome --dart-define=API_BASE_URL=http://127.0.0.1:8080/api/v1
flutter test --platform chrome test/web_app_test.dart
flutter build web --release --no-web-resources-cdn
```

The web app starts only in phone-sized viewports (short side under 600 and long side at most 1000 logical pixels). The release uses the same origin at `/api/v1`. Serve it over HTTPS or localhost for browser crypto. Login tokens and tracker preferences use tab session storage. The web app has no SQLite database, queued writes, access file import, offline exports, background GPS attendance, native photo recovery or APK updates. Each web cart is one server transaction. A failed request can be retried with the same cart open. Check history before re-entering an unconfirmed sale.

## Docker and GitHub Actions

This workflow triggers only on `website` (`push` to `website` or manual `workflow_dispatch` from `website`). Each push to `website` builds, checks Nginx, and publishes a uniquely tagged image to `ghcr.io/realsuraj/promoter_app`. Set the repository variable `UDI_AUTO_DEPLOY=true` to deploy on push. Running the workflow manually from `website` also deploys. The SSH release uses the published digest.

1. Connect the existing `udi-backend:8080` service to the external Docker network `udi-edge`. The web container proxies API requests over this network.
2. Install `deploy/compose.yaml` under the root-owned directory `/opt/udi/promoter-web`. Create `runtime.env` there with `PROMOTER_WEB_PORT=18444`. Install `deploy/apply-release.sh` as the root-owned executable `/usr/local/sbin/udi-promoter-web-release`.
3. Use a dedicated SSH key with the forced command `sudo -n /usr/local/sbin/udi-promoter-web-release` and limit its sudo rule to this command without arguments. Set GitHub variables `SERVER_HOST`, `SERVER_USER` and optionally `SERVER_PORT`. Configure `SERVER_SSH_KEY` and `SERVER_KNOWN_HOSTS` as production environment secrets.
4. Point `https://login.udiservice.com` at `127.0.0.1:18444` using `deploy/host-nginx.conf` (21 MB request limit and forwarded `Host`, `X-Forwarded-For` and `X-Forwarded-Proto` headers). Keep the admin site (`https://udiadmin.udiservice.com`) on its existing port. The release checks `/healthz` and expects HTTP 401 for an unauthenticated request to `/api/v1/promoter/sales`.
