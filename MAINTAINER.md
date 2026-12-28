# TRCF ERP — Ghi chú cho người phát hành bản cài

Tài liệu nội bộ (khách không cần đọc). Mô tả bộ cài hoạt động ra sao và **những việc
phải làm một lần** để lệnh cài một dòng chạy được.

---

## 0. Giao một khách mới — checklist 5 phút

**① Tạo token cho khách** → https://github.com/settings/tokens/new
- Note: tên khách (vd `TRCF — Quán Mimosa`) · Expiration: **No expiration**
- Scopes: ✅ **`read:packages`** — **CHỈ ô này**, tuyệt đối không tick `repo`
- Bấm *Generate token*, copy chuỗi `ghp_…` (chỉ hiện một lần)

**② Chuẩn bị máy chủ của quán**
- Ubuntu 22.04/24.04 · 2 CPU · 4 GB RAM · 20 GB đĩa
- Cắm dây/wifi **cùng mạng** với máy thu ngân + tablet bếp
- Đặt **IP tĩnh** (hoặc DHCP reservation ở router) — nếu không, mai IP đổi là mọi máy mất kết nối

**③ Gửi khách lệnh cài** — [README.md](README.md) phần A, hai lệnh: cài Docker, rồi `erp-go.sh` kèm token
(dựng thẳng backend Go trên máy trắng, không qua NestJS). **Có bản mới đã chạy ổn ở một quán ⇒ đổi `DEFAULT_GO_TAG` /
`DEFAULT_APP_TAG` đầu `install/erp-go.sh`** — đó là bản khách nhận khi cài mới. Cập nhật máy đã cài: `deploy-go.sh
--go-tag … --app-tag …`. `erp.sh` + `db-moi.sh` chỉ còn cho quán đang chạy NestJS.

**④ Bàn giao**
- Chỉ khách mở địa chỉ đó trên máy thu ngân / tablet / điện thoại (cùng wifi)
- Mật khẩu quản trị là mặc định `1234567890@` (quy ước chung với khách), đổi được
  trong mục Tài khoản. Riêng quán cài kèm `--domain` (mở ra internet) thì nên đổi,
  vì mật khẩu mặc định nằm trong `install/ubuntu.sh` của repo công khai.
- Bật sao lưu tự động (docs/README-CHI-TIET.md §8) — làm luôn, đừng để "hôm sau"
- Đưa khách file [README.md](README.md) làm sổ tay vận hành

**⑤ Ghi lại** khách nào dùng token nào (để sau này thu hồi đúng cái cần).

**⑥ Quán có bật đặt hàng Zalo Mini App?** → làm thêm [ZALO-CHECKLIST.md](ZALO-CHECKLIST.md)
(cổng vào `/zalo-checkout/*`, HTTPS, gác IP, quyền `zalo_orders.*`, loại đơn `ZALO` ở máy in,
PTTT `ZALO`, Thiết lập kênh Zalo, deploy mini app). Bỏ qua nếu quán không bật kênh này.
Thiếu bước ở đó thì hỏng **im lặng**: khách trả tiền xong mà quán không thấy đơn.
Trước khi đẩy bản mới, chạy `bash install/check-config.sh` trên máy phát hành — script
kiểm hai bất biến cổng vào mà thư mục này không có test nào bảo vệ: `.env` chưa khai
`ZALO_ALLOWED_IPS` thì allowlist phải MỞ (khai rỗng là Caddy chặn sạch Zalo mà
`caddy validate` vẫn báo hợp lệ), và route `/zalo-checkout/*` phải đứng TRƯỚC `@backend`.

Có domain riêng thì thêm `--domain erp.quan.vn` vào cuối lệnh ③ (DNS phải trỏ về IP
máy chủ trước, và cổng 80/443 phải mở ra internet) — Caddy tự cấp HTTPS.

---

## 1. Kiến trúc bản giao khách

```
                 máy khách trong quán (cùng wifi)
                              │
                     http://<IP máy chủ>          ← MỘT địa chỉ duy nhất
                              │
                      ┌───────▼────────┐
                      │     caddy      │  cổng 80/443 · tự cấp HTTPS khi có domain
                      └───┬────────┬───┘
        /socket.io/*      │        │      còn lại
        /shop/*           │        │
                  ┌───────▼──┐  ┌──▼─────────┐
                  │ backend  │  │  frontend  │
                  │  :3333   │◄─┤ BFF /api   │  (nội bộ Docker, không lộ ra ngoài)
                  └────┬─────┘  └────────────┘
                       │
                 ┌─────▼─────┐
                 │ postgres  │  volume pgdata
                 └───────────┘
```

**Vì sao có Caddy** — không chỉ để lấy HTTPS. Nó gộp frontend + backend về **một origin**,
nhờ đó `NEXT_PUBLIC_WS_URL` không cần baked vào bundle lúc build: trình duyệt nối WebSocket
về chính origin đang mở, Caddy đẩy `/socket.io/*` sang backend. Một ảnh `:latest` dùng chung
cho **mọi khách, mọi IP LAN, mọi domain**. (Trước đây baked cứng `http://localhost:3333` →
màn bếp trên tablet nối hụt vì `localhost` của tablet không phải máy chủ.)

Định tuyến trong `Caddyfile`:

| Đường dẫn | Đích | Lý do |
|---|---|---|
| `/socket.io/*` | backend | WebSocket màn bếp + màn khách (045) |
| `/shop/*` | backend | BFF công khai cho Zalo Mini App (046) |
| còn lại | frontend | Giao diện + BFF `/api` (gắn Bearer, RBAC ở backend) |

Thêm route public mới cho backend → bổ sung vào matcher `@backend`.

---

## 2. Việc phải làm MỘT LẦN

### 2.1 Giữ các package GHCR ở chế độ **private** (quyết định đã chốt)

Không cần làm gì trên GitHub — package mặc định private. **Đừng** chuyển sang public.

| Package | Nguồn |
|---|---|
| `trcf-erp-backend` | repo `trcf_erp_backend`, push `main` |
| `trcf-erp-frontend` | repo `trcf_erp_frontend` (giao diện CHÍNH), push `main` — **từ 11/11/2026**. Trước đó là giao diện cũ: `latest` đóng băng + sha cũ trong package vẫn là giao diện cũ. Package gắn repo `trcf_erp_frontend_v1` ⇒ phải cấp Actions access (Write) cho repo `trcf_erp_frontend` |
| `trcf-erp-frontend-v1` | repo `trcf_erp_frontend_v1` (giao diện CŨ, `/v1`), push `main` — từ 11/11/2026 |
| ~~`trcf-erp-frontend-app`~~ | ngừng đẩy từ 11/11/2026 (đổi thành `trcf-erp-frontend`); sha cũ còn kéo được |
| **`trcf-bridge`** | repo `trcf_bridge`, push `main` (thêm 2026-08) |
| **`trcf-erp-backend-go`** | repo `trcf_erp_backend_golang`, job `publish` trong `ci.yml` khi push `main` xanh (thêm 20/11/2026). CHỈ tag `sha-<short>`, không `latest` — xem §7 |

**Vì sao chương trình in cũng đi qua GHCR:** repo agent private và `dist/` bị gitignore, nên quán
không có đường nào `curl` binary về. Đẩy ảnh lên GHCR thì họ dùng **đúng token đã cấp lúc cài
ERP** — không phải phát sinh kênh phân phối thứ hai, không phải cấp thêm quyền. Một ảnh phục vụ
cả hai kiểu cài: chạy thẳng bằng Docker, hoặc `docker cp` binary ra `/usr/local/bin` rồi chạy
bằng systemd (docs/README-CHI-TIET.md §5 hướng dẫn cả hai). Ảnh dựng **đa kiến trúc** amd64 + arm64.

**Lý do:** `dist/` của backend là output `tsc`, **không minify**. Tên hàm, tên biến,
toàn bộ luồng nghiệp vụ (engine sổ cái tiền, sổ cái kho, RBAC…) đọc được nguyên vẹn
nếu ai đó `docker pull` được ảnh. `removeComments: true` chỉ xoá chú thích.
(Frontend thì Next.js minify thật — khó đọc hơn nhiều, nhưng phải cùng chế độ với backend
thì mới có tác dụng.)

Muốn sau này chuyển sang public mà vẫn kín logic → phải **bundle + minify backend**
(esbuild/webpack) trước khi đóng ảnh. Rủi ro: NestJS phụ thuộc decorator metadata và
TypeORM entity — bundle sai là gãy lúc runtime, phải test kỹ. Hiện **chưa làm**.

### 2.2 Cấp token cho khách

Xem quy trình đầy đủ ở **[§6 Quản lý token](#6-quản-lý-token-cấp-cho-khách)**.

### 2.3 Build lại ảnh frontend sau thay đổi same-origin WS

Ba file đã sửa ở repo frontend — **phải push để CI build lại ảnh** thì bộ cài mới hoạt động đúng:

| File | Thay đổi |
|---|---|
| `src/lib/realtime.ts` | Mặc định WS base = `""` (same-origin) thay vì `http://localhost:3333`; thêm fallback transport `polling` |
| `Dockerfile` | `ARG NEXT_PUBLIC_API_URL` / `NEXT_PUBLIC_WS_URL` mặc định **rỗng** |
| `.github/workflows/release.yml` | Bỏ default `http://localhost:3333` khỏi build args |

Kiểm tra: repo frontend → **Settings → Variables** phải **KHÔNG** có `NEXT_PUBLIC_WS_URL`
/ `NEXT_PUBLIC_API_URL` (nếu có, xoá đi — chúng sẽ ghi đè same-origin).

### 2.4 Đẩy repo deploy này lên public

Lệnh cài đọc file thẳng từ `raw.githubusercontent.com` nên repo `fnberp_deploy`
phải **public** (hiện đã public) và các file phải nằm ở nhánh `main`:

```
install/ubuntu.sh      ← đích của lệnh curl | bash
docker-compose.yml
Caddyfile
.env.example
```

URL trong script và README:
`https://raw.githubusercontent.com/nguyentrucanhtuan/fnberp_deploy/main/…`

Đổi tên repo/nhánh → phải sửa hằng `RAW_BASE` ở đầu `install/ubuntu.sh` **và** các URL
trong `README.md`. Khi thử nghiệm có thể trỏ nguồn khác không cần sửa file:

```bash
TRCF_RAW_BASE=https://raw.githubusercontent.com/<user>/<repo>/<branch> bash install/ubuntu.sh
```

---

## 3. Quy trình phát hành bản mới

```
push main (backend hoặc frontend)
        │
        ▼
GitHub Actions release.yml  →  build ảnh  →  ghcr.io/…:latest + :sha-<short>
        │
        ▼
khách chạy:  curl … | bash -s -- --update      (hoặc docker compose pull && up -d)
```

Ghim phiên bản cho một khách cụ thể: `--tag sha-a1b2c3d` (script ghi `IMAGE_TAG` vào `.env`).

Trước khi phát hành ảnh mới, tự kiểm tra bộ cài:

```bash
# Kiểm cú pháp
bash -n install/ubuntu.sh
docker compose --env-file <(sed 's/thay-.*/x/' .env.example) config -q

# Kiểm Caddyfile cả 2 chế độ
docker run --rm -v "$PWD/Caddyfile:/etc/caddy/Caddyfile:ro" -e SITE_ADDRESS=":80" \
  caddy:2-alpine caddy validate --config /etc/caddy/Caddyfile
docker run --rm -v "$PWD/Caddyfile:/etc/caddy/Caddyfile:ro" -e SITE_ADDRESS="erp.test.vn" \
  caddy:2-alpine caddy validate --config /etc/caddy/Caddyfile
```

Thử cài thật trên VM Ubuntu sạch (Multipass/VirtualBox/VPS) trước khi giao khách.

---

## 4. Script cài — điểm cần biết

- **Idempotent**: chạy lại nhiều lần an toàn. Đã có `.env` thì **giữ nguyên** (không ghi đè
  mật khẩu/secret cũ), chỉ pull + up lại.
- **Không tương tác**: chạy được qua `curl | bash` (stdin đã bị chiếm bởi chính script nên
  không dùng `read`). Mọi lựa chọn truyền qua cờ dòng lệnh.
- **Sinh secret**: `DB_PASSWORD` (hex 24), `JWT_SECRET`/`AUTH_SECRET` (hex 32), mật khẩu admin
  (14 ký tự chữ-số). `.env` và `thong-tin-dang-nhap.txt` đều `chmod 600`.
- **Phát hiện IP LAN**: `ip route get 1.1.1.1` → fallback `hostname -I` → fallback `localhost`.
- **Nhóm docker**: thêm user vào nhóm nhưng phiên hiện tại chưa có hiệu lực → script tự dùng
  `sudo docker` cho tới hết lần chạy, và nhắc khách đăng nhập lại.
- **ufw**: nếu đang bật thì tự mở cổng 80 (và 443 khi có `--domain`).
- **Chờ healthy**: tối đa 5 phút dựa trên healthcheck của service `frontend` (service này
  `depends_on` backend healthy → backend đã chạy xong migration + seed).

---

## 5. Bảo mật đã tính

| | |
|---|---|
| Cổng lộ ra ngoài | Chỉ 80/443 (caddy). `backend:3333` và `postgres:5432` **không publish** |
| Secret | Sinh ngẫu nhiên trên máy khách, mỗi cài đặt một giá trị; file `chmod 600` |
| Source code | Không có trên máy khách; ảnh đã strip `.map` / `.d.ts` |
| Token đăng nhập | httpOnly cookie, BFF `/api` gắn Bearer; trình duyệt không giữ JWT |
| HTTPS | Tự động khi cài với `--domain` |

**Còn thiếu trước khi coi là production đầy đủ** (xem các file `specs/*/IMPROVEMENTS.md`):
mã hoá secret at-rest trong bảng `system_settings`, giám sát/cảnh báo, kiểm thử tải,
xác minh tài khoản thật cho Minvoice / Zalo / cổng thanh toán, và **kiểm tra bản sao lưu
phục hồi được** (khách hay bỏ qua mục này).

---

## 6. Quản lý token cấp cho khách

### 6.1 Tạo token

GitHub → **Settings** → **Developer settings** → **Personal access tokens** →
**Tokens (classic)** → **Generate new token (classic)**:

| Trường | Điền |
|---|---|
| **Note** | Tên khách, ví dụ `TRCF — Quán Mimosa` (để biết thu hồi cái nào) |
| **Expiration** | **No expiration** (xem 6.3) |
| **Scopes** | ✅ **`read:packages`** — **CHỈ MỘT ô này**, không tick gì thêm |

Bấm **Generate token** → copy chuỗi `ghp_…` **ngay** (GitHub chỉ hiện một lần).

> ⚠️ **Phải là "Tokens (classic)"**. GitHub Docs: *"GitHub Packages only supports
> authentication using a personal access token (classic)."* Fine-grained token **không có**
> scope `read:packages` → không kéo được ảnh.
>
> ⚠️ **Chỉ tick `read:packages`**. Tick thêm `repo` là token đọc được **toàn bộ mã nguồn
> private** của bạn — mất trắng mục đích giữ private.

### 6.2 Token dùng được tới đâu

| Câu hỏi | Trả lời |
|---|---|
| Tạo được bao nhiêu token? | **Không giới hạn** — GitHub không công bố mức trần |
| Một token cài đi cài lại trên cùng một máy? | **Được, không giới hạn số lần** |
| Token có bị khoá theo máy không? | **KHÔNG** — token không gắn với máy nào cả |
| Vậy khách đưa token cho người khác? | Người đó **kéo được ảnh**. "Mỗi khách một token" là quy ước của bạn để **truy vết + thu hồi riêng**, GitHub không tự ép |
| Token làm được gì ngoài kéo ảnh? | Không gì cả (chỉ `read:packages`): không đọc source, không push, không xoá |

Docker lưu thông tin đăng nhập vào `~/.docker/config.json` sau lần đầu, nên các lần
`docker compose pull` sau **không cần nhập lại token**.

### 6.3 Vì sao chọn "No expiration"

Token hết hạn = khách **không cập nhật được** cho tới khi bạn cấp token mới (hệ thống
đang chạy thì vẫn chạy bình thường — chỉ chặn `pull`). Đặt không hết hạn rồi **chủ động
thu hồi** khi ngừng hợp tác thì kiểm soát tốt hơn là để nó chết bất ngờ giữa chừng.

Lưu ý: GitHub **tự xoá token không dùng suốt 1 năm**. Khách cả năm không cập nhật →
lần cập nhật sau sẽ cần token mới.

### 6.4 Thu hồi

**Settings → Developer settings → Personal access tokens (classic)** → chọn token của
khách đó → **Delete**. Có hiệu lực ngay, và **chỉ khách đó** bị ảnh hưởng (đây là lý do
nên cấp riêng từng khách thay vì dùng chung một token).

Thu hồi **không** làm sập hệ thống đang chạy của khách — chỉ chặn tải bản mới.

### 6.5 Giao token cho khách

Gửi kèm lệnh đã điền sẵn token, dặn khách dán nguyên văn:

```bash
cd ~ && curl -fsSL https://raw.githubusercontent.com/nguyentrucanhtuan/fnberp_deploy/main/install/ubuntu.sh \
  | GHCR_TOKEN=ghp_xxxxxxxxxxxx bash
```

Dùng dạng `GHCR_TOKEN=` (biến môi trường) thay vì `--ghcr-token` — token không lọt vào
`~/.bash_history` và không hiện trong `ps` của người dùng khác trên máy.

Nên gửi qua kênh riêng (Zalo cá nhân/email), **không** đăng lên nhóm chat chung.

---

## 7. Bộ backend Go — chạy song song bộ NestJS (thêm 20/11/2026)

Spec: [`specs/061-go-backend/deltas/deploy-go.md`](../specs/061-go-backend/deltas/deploy-go.md) (umbrella). **Chưa giao khách** —
ngày chuyển quán là story 620.5, sau khi qua 620.2 (so 428 route) + 620.3 (chạy thử toàn hệ) + 620.4 (diễn tập).

| | NestJS (mặc định) | Go |
|---|---|---|
| Compose | `docker-compose.yml` | `docker-compose.go.yml` |
| Lệnh | `install/erp.sh` | `install/deploy-go.sh --go-tag sha-<commit>` |
| Ảnh backend | `trcf-erp-backend:${BACKEND_IMAGE_TAG}` | `trcf-erp-backend-go:${GO_BACKEND_IMAGE_TAG}` |
| Migrate | backend tự chạy lúc boot (cổng sao lưu 551.1) | script: `pg_dump` → `migrate bootstrap` → `up` → `seed-shop` → `setup-db-roles` |
| Secret token | `JWT_SECRET`, hạn `JWT_EXPIRES` (7d) | `JWT_SECRET_GO`, hạn `JWT_EXPIRES_GO` (mặc định 8h, ADR-4) |

- Hai tệp cùng tên project + cùng volume ⇒ **chỉ một backend chạy**. Service vẫn tên `backend` ⇒ `Caddyfile` dùng chung.
- `deploy-go.sh` ghi `COMPOSE_FILE=docker-compose.go.yml` vào `.env` ⇒ `docker compose ps/logs/restart` gõ tay trong
  `~/fnberp` tự nhắm bộ Go. Script cũng lưu một bản chính nó ở `~/fnberp/deploy-go.sh` để gọi lùi.
- **Lùi:** `bash ~/fnberp/deploy-go.sh --rollback` — xoá `COMPOSE_FILE`, bật lại bộ NestJS. Database giữ nguyên
  (NestJS bỏ qua `goose_db_version`); hỏng dữ liệu thì khôi phục bản dump ở `~/fnberp/backups-go/` (script in lệnh).
- **Đầu vào bắt buộc:** database NestJS đứng đúng migration 158 (`ZaloOrderChannel1783744200000`, NestJS `sha-199f185`; khớp `LastTypeORMMigration` trong `embed.go` của Go). Go nâng
  baseline thì sửa cả hai hằng `NEST_LAST_MIGRATION`/`NEST_MIGRATION_COUNT` đầu script.
- **Bẫy đã chặn:** `.env` quán có `R2_ACCOUNT_ID` (sao lưu NestJS) — compose Go cố ý KHÔNG truyền `R2_*`, nếu không Go
  bật driver ảnh R2 và từ chối khởi động vì thiếu `R2_BUCKET`. Container Go chạy uid `100:101` (= user `app` của ảnh
  NestJS) để hai bên ghi được ảnh của nhau trong volume `uploads`.
- **Go chưa có:** AI marketing (`brand_marketing`/Gemini); cổng sao lưu tự động trong backend (script lo dump).
- `erp.sh --update` chạy trên máy đang ở Go sẽ làm việc với bộ Go (vì `COMPOSE_FILE`) — muốn về NestJS thì `--rollback` trước.

