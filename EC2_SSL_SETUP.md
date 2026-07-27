# Runbook cài SSL thủ công trên EC2

Tài liệu này áp dụng cho kiến trúc hiện tại:

- EC2 public trực tiếp, không có Load Balancer.
- Website chạy bằng Docker Compose và image `nginx:1.27-alpine`.
- Container Compose cũ đang chạy HTTP trên port 80.
- Domain: `changsin.com.au` và `www.changsin.com.au`.
- Certificate production được cấp bởi Let's Encrypt thông qua Certbot `webroot`.

Thực hiện lần lượt từ trên xuống. Không chạy cấu hình production HTTPS trước
khi bước cấp certificate đã thành công.

## 0. Khai báo thư mục dự án

SSH vào EC2 và chuyển đến đúng thư mục chứa `docker-compose.yml`:

```bash
cd /home/ubuntu/changsin-site
export CHANGSIN_PROJECT_DIR="$PWD"
```

Nếu source nằm ở đường dẫn khác, thay lệnh `cd` cho đúng.

Kiểm tra container cũ đang chạy:

```bash
docker compose ps
docker compose logs --tail=50 nginx
```

Lưu cấu hình Compose hiện tại để tham khảo khi cần rollback:

```bash
docker compose config > /tmp/changsin-compose-before-ssl.yml
```

Không cần chạy `docker compose down`. Lệnh `up -d --force-recreate` ở các bước
sau sẽ thay container cũ, với thời gian gián đoạn chỉ khoảng vài giây.

## 1. Kiểm tra DNS và Security Group

Kiểm tra hai domain:

```bash
getent ahostsv4 changsin.com.au
getent ahostsv4 www.changsin.com.au
```

Cả hai phải trả về public IP hoặc Elastic IP của EC2 này. Nếu domain có bản ghi
`AAAA` nhưng EC2 chưa cấu hình IPv6, hãy sửa hoặc xóa bản ghi `AAAA` trước khi
tiếp tục.

Trong AWS Console, Security Group gắn với EC2 phải có inbound:

| Type  | Protocol | Port | Source |
|-------|----------|------|--------|
| HTTP  | TCP      | 80   | `0.0.0.0/0` |
| HTTPS | TCP      | 443  | `0.0.0.0/0` |
| SSH   | TCP      | 22   | IP quản trị của bạn |

Nếu sử dụng IPv6, thêm rule port 80 và 443 từ `::/0`.

Let's Encrypt HTTP-01 luôn xác minh domain qua port 80. Vì vậy port 80 phải tiếp
tục mở sau khi HTTPS hoạt động; Nginx sẽ redirect các request thông thường sang
HTTPS.

Tài liệu chính thức:

- <https://letsencrypt.org/ca/docs/challenge-types/>
- <https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/security-group-rules-reference.html>

## 2. Đưa source SSL mới lên EC2

Đồng bộ phiên bản source mới lên đúng `CHANGSIN_PROJECT_DIR` bằng Git hoặc quy
trình deploy đang sử dụng.

Sau khi đồng bộ, phải có đủ các file sau:

```text
docker-compose.yml
docker-compose.prod.yml
nginx/http.conf
nginx/prod.conf
scripts/reload-nginx-prod.sh
certbot/www/.gitkeep
```

Kiểm tra:

```bash
cd "$CHANGSIN_PROJECT_DIR"

ls -l \
  docker-compose.yml \
  docker-compose.prod.yml \
  nginx/http.conf \
  nginx/prod.conf \
  scripts/reload-nginx-prod.sh

docker compose config
```

## 3. Chuyển container cũ sang cấu hình HTTP bootstrap

Tạo webroot cho ACME:

```bash
mkdir -p certbot/www/.well-known/acme-challenge
```

Recreate container bằng cấu hình HTTP mới:

```bash
docker compose up -d --force-recreate
docker compose ps
docker compose exec nginx nginx -t
```

Kiểm tra log:

```bash
docker compose logs --tail=100 nginx
```

### Kiểm tra đường dẫn ACME trước khi xin certificate

Tạo một file test:

```bash
printf 'acme-ok\n' \
  > certbot/www/.well-known/acme-challenge/changsin-test
```

Kiểm tra trực tiếp qua container:

```bash
curl \
  -H 'Host: changsin.com.au' \
  http://127.0.0.1/.well-known/acme-challenge/changsin-test
```

Kết quả phải là:

```text
acme-ok
```

Kiểm tra qua domain public:

```bash
curl \
  http://changsin.com.au/.well-known/acme-challenge/changsin-test

curl \
  http://www.changsin.com.au/.well-known/acme-challenge/changsin-test
```

Cả hai cũng phải trả về `acme-ok`. Nên kiểm tra thêm từ máy cá nhân hoặc điện
thoại dùng mạng khác để chắc chắn port 80 truy cập được từ Internet.

Xóa file test:

```bash
rm certbot/www/.well-known/acme-challenge/changsin-test
```

Nếu bước này thất bại, dừng lại và kiểm tra DNS, Security Group, firewall EC2 và
volume `/var/www/certbot`. Không chạy Certbot cho đến khi cả hai domain trả về
`acme-ok`.

## 4. Cài Certbot trên EC2

Kiểm tra hệ điều hành và Certbot hiện tại:

```bash
cat /etc/os-release
command -v certbot || true
```

### Ubuntu có Snap

Nếu chưa có `snap`, cài `snapd`:

```bash
sudo apt update
sudo apt install -y snapd
```

Nếu `certbot` chưa được cài:

```bash
sudo snap install --classic certbot
sudo ln -s /snap/bin/certbot /usr/local/bin/certbot
```

Kiểm tra:

```bash
certbot --version
```

Nếu EC2 không chạy Ubuntu hoặc không hỗ trợ Snap, chọn đúng hệ điều hành tại
trang cài đặt chính thức rồi quay lại bước 5:

<https://certbot.eff.org/instructions?ws=other&os=snap>

Không dùng `certbot --nginx`, vì Nginx đang nằm trong container. Cấu hình này sử
dụng `certbot certonly --webroot`.

## 5. Cấp certificate production lần đầu

Thay `YOUR_EMAIL@example.com` bằng email thật:

```bash
cd "$CHANGSIN_PROJECT_DIR"

sudo certbot certonly \
  --cert-name changsin.com.au \
  --webroot \
  --webroot-path "$CHANGSIN_PROJECT_DIR/certbot/www" \
  -d changsin.com.au \
  -d www.changsin.com.au \
  --email YOUR_EMAIL@example.com \
  --agree-tos \
  --no-eff-email
```

Nếu thành công, Certbot thông báo certificate được lưu dưới:

```text
/etc/letsencrypt/live/changsin.com.au/fullchain.pem
/etc/letsencrypt/live/changsin.com.au/privkey.pem
```

Xác nhận:

```bash
sudo certbot certificates

sudo test \
  -f /etc/letsencrypt/live/changsin.com.au/fullchain.pem

sudo test \
  -f /etc/letsencrypt/live/changsin.com.au/privkey.pem

sudo openssl x509 \
  -in /etc/letsencrypt/live/changsin.com.au/fullchain.pem \
  -noout \
  -subject \
  -issuer \
  -dates
```

Nếu Certbot thất bại, website vẫn tiếp tục chạy HTTP. Không chuyển sang bước 6
cho đến khi hai file certificate trên tồn tại.

## 6. Kiểm tra Nginx HTTPS trước khi thay container đang chạy

Chạy một container tạm chỉ để test cấu hình:

```bash
cd "$CHANGSIN_PROJECT_DIR"

docker run --rm \
  -v "$CHANGSIN_PROJECT_DIR/nginx/prod.conf:/etc/nginx/conf.d/default.conf:ro" \
  -v /etc/letsencrypt:/etc/letsencrypt:ro \
  nginx:1.27-alpine \
  nginx -t
```

Kết quả bắt buộc phải có:

```text
syntax is ok
test is successful
```

## 7. Bật HTTPS production

Kiểm tra Compose sau khi merge:

```bash
docker compose \
  -f docker-compose.yml \
  -f docker-compose.prod.yml \
  config
```

Recreate container:

```bash
docker compose \
  -f docker-compose.yml \
  -f docker-compose.prod.yml \
  up -d --force-recreate
```

Kiểm tra trạng thái, cấu hình và log:

```bash
docker compose \
  -f docker-compose.yml \
  -f docker-compose.prod.yml \
  ps

docker compose \
  -f docker-compose.yml \
  -f docker-compose.prod.yml \
  exec nginx nginx -t

docker compose \
  -f docker-compose.yml \
  -f docker-compose.prod.yml \
  logs --tail=100 nginx
```

## 8. Xác nhận HTTPS và redirect

```bash
curl -I http://changsin.com.au
curl -I http://www.changsin.com.au
curl -I https://changsin.com.au
curl -I https://www.changsin.com.au
```

Hai URL HTTP phải trả về redirect `301` tới HTTPS. Hai URL HTTPS phải kết nối
thành công.

Kiểm tra certificate mà public domain đang trả về:

```bash
echo \
  | openssl s_client \
      -connect changsin.com.au:443 \
      -servername changsin.com.au \
      2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates
```

Mở bằng trình duyệt:

- <https://changsin.com.au>
- <https://www.changsin.com.au>

## 9. Cấu hình reload Nginx sau khi tự gia hạn

Certbot cài bằng Snap thường đã có systemd timer tự chạy. Kiểm tra:

```bash
systemctl list-timers --all | grep certbot
```

Đăng ký deploy hook đã có trong repository:

```bash
cd "$CHANGSIN_PROJECT_DIR"
chmod +x scripts/reload-nginx-prod.sh

sudo install -d \
  -m 755 \
  /etc/letsencrypt/renewal-hooks/deploy

sudo ln -s \
  "$(readlink -f scripts/reload-nginx-prod.sh)" \
  /etc/letsencrypt/renewal-hooks/deploy/reload-changsin-nginx
```

Chạy hook thủ công để xác nhận nó tìm đúng project:

```bash
sudo \
  /etc/letsencrypt/renewal-hooks/deploy/reload-changsin-nginx
```

Test toàn bộ quy trình renewal và chạy deploy hook:

```bash
sudo certbot renew --dry-run --run-deploy-hooks
```

`--run-deploy-hooks` cần thiết nếu muốn deploy hook cũng chạy trong chế độ
`--dry-run`. Khi gia hạn thật, hook sẽ tự chạy sau khi certificate mới được cấp
thành công và reload Nginx trong container.

Tài liệu chính thức:

- <https://certbot.eff.org/instructions?os=snap&ws=other>
- <https://eff-certbot.readthedocs.io/en/stable/using.html#renewing-certificates>

## 10. Các lệnh vận hành sau này

Xem certificate:

```bash
sudo certbot certificates
```

Test renewal:

```bash
sudo certbot renew --dry-run --run-deploy-hooks
```

Xem log Certbot:

```bash
sudo tail -n 200 /var/log/letsencrypt/letsencrypt.log
```

Xem log Nginx:

```bash
cd "$CHANGSIN_PROJECT_DIR"

docker compose \
  -f docker-compose.yml \
  -f docker-compose.prod.yml \
  logs --tail=200 nginx
```

Mỗi lần deploy production, luôn dùng đủ hai file Compose:

```bash
docker compose \
  -f docker-compose.yml \
  -f docker-compose.prod.yml \
  up -d
```

Nếu chỉ chạy `docker compose up -d`, website sẽ quay lại cấu hình HTTP bootstrap
và không phục vụ HTTPS.

## Rollback khẩn cấp về HTTP

Nếu container production không chạy sau khi bật HTTPS:

```bash
cd "$CHANGSIN_PROJECT_DIR"

docker compose \
  -f docker-compose.yml \
  up -d --force-recreate

docker compose ps
docker compose logs --tail=100 nginx
```

Lệnh này đưa website về cấu hình HTTP bootstrap. Certificate trong
`/etc/letsencrypt` không bị xóa và có thể dùng lại sau khi sửa lỗi.

Không xóa thủ công:

```text
/etc/letsencrypt
```

Không commit hoặc sao chép `privkey.pem` vào source code.

## Lỗi thường gặp

### Certbot báo timeout hoặc connection refused

- Port 80 chưa mở trong EC2 Security Group.
- Firewall trong EC2 đang chặn port 80.
- DNS chưa trỏ tới đúng EC2.
- Bản ghi IPv6 `AAAA` đang trỏ sai.

### Certbot báo unauthorized hoặc invalid response

- Chạy lại bước kiểm tra `acme-ok`.
- Kiểm tra mount `./certbot/www:/var/www/certbot:ro`.
- Kiểm tra `nginx/http.conf` đang được container sử dụng.

### Nginx báo không tìm thấy `fullchain.pem`

- Certificate chưa được cấp thành công.
- Certbot tạo certificate với tên khác; kiểm tra bằng
  `sudo certbot certificates`.
- Production Compose chưa mount `/etc/letsencrypt:/etc/letsencrypt:ro`.

### Port 80 hoặc 443 đã được sử dụng

```bash
sudo ss -lntp | grep -E ':(80|443)[[:space:]]'
```

Chỉ container `changsin-nginx` nên chiếm hai port này. Kiểm tra xem có Nginx,
Apache hoặc container khác đang chạy trực tiếp trên EC2 hay không.
