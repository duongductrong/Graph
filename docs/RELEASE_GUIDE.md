# Hướng dẫn phát hành Graph

Có hai cách phát hành, cùng chạy một script `scripts/release/release.sh`:

| | Thủ công trên máy | CI/CD (GitHub Actions) |
|---|---|---|
| Kích hoạt | `./release ship` | Nút **Run workflow**, hoặc push commit `release(patch): …` |
| Cấu hình | `.env.release` + Keychain + `gh auth login` | secrets và variables trên GitHub |
| Chi phí | Miễn phí | Tốn phút macOS (repo private bị tính đắt) |

Chỉ chạy **một** cách cho mỗi bản phát hành, vì cả hai đều đẩy commit và tag lên `master`.

## Một lần phát hành làm gì

1. Preflight: cây sạch, đúng nhánh, không đi sau `origin`, đủ tool, khoá và cấu hình.
2. Tăng `MARKETING_VERSION` và build number trong `project.yml` và `Graph.xcodeproj`.
3. Build universal (arm64 + x86_64), ký Developer ID từ trong ra ngoài (Sparkle, `graph-askpass`, app).
4. Đóng DMG, ký, notarize, staple.
5. Ký EdDSA cho Sparkle, tạo release notes, thêm item vào `appcast.xml` và `CHANGELOG.md`.
6. Tạo release `vX.Y.Z` kèm DMG trên repo public `atcharm/Graph`.
7. Commit `chore(release): vX.Y.Z`, tạo tag, push (repo source).
8. Đưa `appcast.xml` lên `atcharm/Graph`. Từ lúc này người dùng thấy bản mới.

**Hai repo:** source nằm ở `duongductrong/Graph` (private). `atcharm/Graph` (public) chỉ chứa
README, `appcast.xml` và các GitHub Release. Hai địa chỉ nằm trong `scripts/release/lib.sh`:

- Feed: `https://raw.githubusercontent.com/atcharm/Graph/master/appcast.xml`
- DMG: `https://github.com/atcharm/Graph/releases/download/vX.Y.Z/Graph-X.Y.Z.dmg`

> URL feed được nhúng vào mọi bản app đã phát hành. Đừng đổi tên repo, đổi nhánh `master` hay chuyển
> repo về private. `raw.githubusercontent.com` cache vài phút, nên bản mới có thể hiện chậm một chút.

---

## A. Cấu hình một lần

### A1. Công cụ

```bash
brew install create-dmg gh xcodegen
```

```bash
gh auth status || gh auth login
```

### A2. Repo phát hành

Tạo một lần. `--add-readme` bắt buộc vì release cần có sẵn commit trên `master`.

```bash
gh repo create atcharm/Graph --public --add-readme
```

Tài khoản `gh` của bạn cần quyền ghi vào repo này.

### A3. `.env.release`

```bash
./release setup
```

Lệnh tạo `.env.release` (đã gitignore). Mở file đó và điền:

| Biến | Giá trị |
|---|---|
| `GRAPH_SIGN_IDENTITY` | SHA-1 của chứng chỉ Developer ID. Máy bạn có hai chứng chỉ team XMHV5GH2Z7; Lens đang dùng `AF10AF9C57A53470D88DEDF53196A0927B3E7CEF` |
| `GRAPH_NOTARY_PROFILE` | Giữ `lensformac-notary` (profile gắn với Apple ID + team nên dùng chung được) |
| `GRAPH_POLAR_ORG_ID` | Organization UUID trên Polar (`polar.sh`) — public, nhúng vào `Info.plist` |
| `GRAPH_POLAR_BENEFIT_PERSONAL_ID` / `_LIFETIME_ID` / `_TEAM_ID` | Benefit UUID từng gói trên Polar |
| `GRAPH_POLAR_CHECKOUT_URL` / `GRAPH_POLAR_PORTAL_URL` | Link mua license và Customer Portal trên Polar |
| `POLAR_SANDBOX_ORG_ID` / `POLAR_SANDBOX_BENEFIT_ID` / `POLAR_SANDBOX_KEY` | *(Chỉ dùng local)* Chạy `./release smoke-polar` test API Polar Sandbox thật, không nhúng vào bản Release |

Xem danh sách chứng chỉ:

```bash
security find-identity -v -p codesigning | grep "Developer ID Application"
```

### A4. Khoá Sparkle và URL feed

`./release setup` (ở A3) cũng tạo cặp khoá EdDSA **riêng cho Graph** trong login Keychain (account
`com.trongduong.graph`, không đụng khoá của Lens), rồi ghi `SPARKLE_PUBLIC_ED_KEY` và
`GRAPH_UPDATE_FEED_URL` vào `project.yml` và `Graph.xcodeproj`. Chạy lại khi bạn đổi giá trị Polar.

**Sao lưu private key ngay** và cất vào password manager:

```bash
scripts/release/sparkle-tool.sh generate_keys -x ~/graph_sparkle_private_key.txt
```

> Mất khoá này thì mọi bản app đã cài không bao giờ nhận được update nữa. Không commit nó, không
> đổi public key sau khi đã phát hành.

### A5. Commit cấu hình và kiểm tra

```bash
git add project.yml Graph.xcodeproj
```

```bash
git commit -m "chore: configure update feed and Sparkle key"
```

```bash
git push
```

```bash
./release doctor
```

`doctor` phải báo **Ready**. Cảnh báo "no feed published yet" là bình thường trước bản đầu tiên.

---

## B. Phát hành thủ công

### Bản đầu tiên

Dùng `--version`, vì bump `patch` từ `1.0.0` sẽ ra `1.0.1`. Repo chưa có tag nên hãy viết notes
tay, nếu không notes sẽ là cả lịch sử commit.

```bash
./release notes stable --version 1.0.0
```

Sửa `release-notes/1.0.0.md` (xoá hết dòng `TODO`), rồi commit và push:

```bash
git add release-notes && git commit -m "docs: release notes 1.0.0" && git push
```

```bash
./release ship stable --version 1.0.0
```

### Soạn release notes bằng AI

```bash
./release notes stable patch --ai
```

Lệnh gửi tiêu đề và mô tả của các commit có đụng đến code app (`Graph/`, `AskpassHelper/`,
`GraphCLI/`, `Vendor/`, `Config/`) kể từ tag trước đến model qua `opencode`, rồi ghi bản nháp vào
`release-notes/<version>.md`. Không gửi diff hay source. Model mặc định là
`opencode-go/deepseek-v4.1-flash`, đổi bằng `GRAPH_NOTES_MODEL` trong `.env.release`.

Đọc, sửa, commit, rồi `./release ship stable patch --require-notes`. File đã có thì lệnh không ghi
đè; muốn soạn lại thì xoá file.

### Các bản sau

```bash
./release ship stable patch
```

`ship` tự chạy: `doctor` → kiểm tra notes → dry run → bắt bạn gõ lại version → phát hành →
`verify`. Notes không bắt buộc: thiếu `release-notes/<version>.md` thì sinh từ commit `feat`/`fix`.

| Lệnh | Việc |
|---|---|
| `./release` | Version hiện tại, feed đang chạy, số commit chưa phát hành |
| `./release doctor` | Kiểm tra máy, không thay đổi gì |
| `./release preview stable patch` | Xem version, build, tag sẽ ra |
| `./release dry-run stable patch` | Build + ký + DMG thử; không notarize, upload, commit hay push |
| `./release ship beta minor` | Phát hành bản beta |
| `./release verify` | Kiểm tra bản mới nhất: feed, DMG, Gatekeeper, staple, GitHub Release |
| `./release github-release <version>` | Tạo lại GitHub Release nếu bước cuối lỗi |
| `./release sync` | Đẩy `appcast.xml` đã commit lên `atcharm/Graph` |
| `./release smoke-polar` | Chạy smoke test thật với Polar Sandbox dùng biến `POLAR_SANDBOX_*` trong `.env.release` |
| `./release test` | Unit test của tooling |

Lần dry run đầu, `create-dmg` điều khiển Finder để dàn cửa sổ DMG; nếu macOS hỏi quyền
**Automation**, hãy cho phép.

---

## C. Phát hành bằng CI/CD

### C1. Secrets và variables

Repo → **Settings** → **Secrets and variables** → **Actions**, hoặc dùng `gh` như dưới.

**Chứng chỉ Developer ID:** Keychain Access → **My Certificates** → chuột phải chứng chỉ
*Developer ID Application* bạn đã chọn ở A3 → **Export** ra `DeveloperID.p12`, đặt mật khẩu.

```bash
base64 -i DeveloperID.p12 | gh secret set DEVELOPER_ID_P12
```

```bash
gh secret set DEVELOPER_ID_P12_PASSWORD
```

**Khoá App Store Connect API** (để notarize): App Store Connect → **Users and Access** →
**Integrations** → **App Store Connect API** → **Team Keys** → tạo khoá role **Developer**, tải
file `.p8` (chỉ tải được một lần). Ghi lại **Key ID** và **Issuer ID**.

```bash
gh secret set ASC_API_KEY_P8 < AuthKey_XXXXXXXXXX.p8
```

```bash
gh secret set ASC_API_KEY_ID
```

```bash
gh secret set ASC_API_ISSUER_ID
```

**Khoá Sparkle** (file đã xuất ở A4):

```bash
gh secret set SPARKLE_PRIVATE_KEY < ~/graph_sparkle_private_key.txt
```

**Quyền ghi vào repo phát hành:** `GITHUB_TOKEN` mặc định không ghi được sang repo khác. Tạo
fine-grained token (Resource owner `atcharm`, chỉ repo `Graph`, quyền **Contents: Read and write**):

```bash
gh secret set RELEASES_TOKEN
```

**Variables** (không bí mật):

```bash
gh variable set GRAPH_SIGN_IDENTITY --body AF10AF9C57A53470D88DEDF53196A0927B3E7CEF
```

> Hiện CI chưa build được: `project.yml` lấy package `LicenseKit` từ `../LicenseKit`, còn workflow
> chỉ checkout repo Graph. Dùng cách thủ công cho tới khi sửa phần này.

**Variables cho Polar licensing** *(tuỳ chọn nếu đã chạy `./release setup` và commit vào `project.yml`; đặt trên GitHub Variables sẽ tự động override khi CI build)*:

```bash
gh variable set GRAPH_POLAR_ORG_ID --body "<polar-org-uuid>"
gh variable set GRAPH_POLAR_BENEFIT_PERSONAL_ID --body "<benefit-personal-uuid>"
gh variable set GRAPH_POLAR_BENEFIT_LIFETIME_ID --body "<benefit-lifetime-uuid>"
gh variable set GRAPH_POLAR_BENEFIT_TEAM_ID --body "<benefit-team-uuid>"
gh variable set GRAPH_POLAR_CHECKOUT_URL --body "https://..."
gh variable set GRAPH_POLAR_PORTAL_URL --body "https://polar.sh/<org>/portal"
```

`XCODE_VERSION` là variable tuỳ chọn (mặc định `26.4`).

Sau đó xoá các file khoá tạm (`DeveloperID.p12`, `AuthKey_*.p8`, file khoá Sparkle) khi đã cất vào
password manager.

### C2. Chạy thử pipeline

Workflow phải có trên `master` trước. Chạy thử không cần secret nào (thiếu chứng chỉ thì ký ad-hoc):

```bash
gh workflow run release.yml --ref master -f dry_run=true
```

```bash
gh run watch
```

Dry run không publish gì. Khi đã đủ secrets, chạy thử lại một lần để chắc chứng chỉ và khoá
Sparkle đọc được.

### C3. Phát hành

Cách 1, nút **Actions → Release → Run workflow**, hoặc:

```bash
gh workflow run release.yml --ref master -f channel=stable -f version=1.0.0
```

(Các bản sau: `-f bump=patch` thay cho `-f version=…`. Bản đầu tiên phải dùng cách này: cách 2 chỉ
biết bump, nên sẽ ra `1.0.1`.)

Cách 2, tự động khi push một commit có tiêu đề bắt đầu bằng `release(...)`:

| Tiêu đề commit | Kết quả |
|---|---|
| `release(patch): …` / `release(minor): …` / `release(major): …` | Bản stable, chỉ từ `master` |
| `release(patch-beta): …` (cũng `minor-beta`, `major-beta`) | Bản beta, từ `master` hoặc `beta` |

```bash
git commit --allow-empty -m "release(patch): ship the latest fixes"
```

```bash
git push
```

Push bình thường không chạy runner macOS. Commit `release(...)` phải là commit **cuối cùng** của lần
push: nếu có commit khác đứng sau nó trong cùng lần push thì không có gì chạy.

### Nhánh `beta`

Đơn giản nhất là phát hành beta ngay từ `master`. Nếu bạn dùng nhánh `beta` riêng, khi merge nó về
`master` sẽ có conflict, vì cả hai nhánh đều có commit release:

- `project.yml`, `Graph.xcodeproj/project.pbxproj`: trong các khối conflict, giữ dòng version và build
  number phía `master`.
- `CHANGELOG.md`: giữ cả hai mục.
- `appcast.xml`: lấy bản của `master` rồi nạp lại các item beta, bằng ba lệnh dưới.

```bash
git checkout --ours appcast.xml
```

```bash
git show MERGE_HEAD:appcast.xml > ~/beta-appcast.xml
```

```bash
python3 scripts/release/appcast.py merge ~/beta-appcast.xml
```

Lệnh `merge` thường in `nothing to add`: nếu sau bản beta đã có bản stable phát hành từ `master` thì
item beta đã được gộp sẵn. Sau đó hoàn tất merge:

```bash
git add project.yml Graph.xcodeproj/project.pbxproj CHANGELOG.md appcast.xml
```

```bash
git commit
```

### C4. Lưu ý

- Sau khi CI phát hành, chạy `git pull --tags` ở máy bạn.
- Hiện `master` không có branch protection. Nếu sau này bắt buộc PR, push của CI sẽ bị từ chối ở
  bước push khi DMG đã public: cho `github-actions` bypass, hoặc phát hành thủ công.
- Nếu thêm package có **build tool plugin**, build dòng lệnh sẽ dừng ở bước xin trust plugin. Khi
  đó thêm `-skipPackagePluginValidation` vào lệnh `xcodebuild archive` trong
  `scripts/release/build.sh` (sau khi đã đọc plugin đó).

---

## D. Kiểm tra sau phát hành

`./release verify` chạy tự động ở cả hai cách. Còn một việc phải làm tay: cài **bản trước** vào
`/Applications`, mở, chọn **Graph → Check for Updates…**, cài bản mới và kiểm tra version.
Kênh beta bật ở **Settings → General → Updates**.

Bản build Debug (Xcode, Runner) cố ý tắt update.

## E. Khi script dừng giữa chừng

Script in sẵn lệnh khôi phục cho đúng bước bị lỗi. Tóm tắt:

| Dừng ở | Tình trạng | Làm gì |
|---|---|---|
| Trước upload | Chưa publish gì | `git checkout -- project.yml Graph.xcodeproj/project.pbxproj appcast.xml CHANGELOG.md`, sửa lỗi, chạy lại |
| Commit / push | DMG đã public, feed chưa đổi | Làm theo lệnh script in, rồi `./release sync` |
| Publish feed / verify | Đã commit và tag | `./release sync`, rồi `./release verify <version>` |

Log nằm ở `build/release/logs/` (CI: artifact `release-logs-<run id>`).

## F. Bản phát hành bị lỗi

- Người dùng **chưa** cập nhật: xoá item lỗi khỏi `appcast.xml`, commit, push, `./release sync`.
- Người dùng **đã** cập nhật: Sparkle không hạ cấp; hãy phát hành bản sửa mới.
- Không xoá DMG đã publish trên `atcharm/Graph` và không revert số build.

## Quy tắc version

| Hiện tại | Kênh + bump | Ra |
|---|---|---|
| `1.0.0` | stable patch / minor / major | `1.0.1` / `1.1.0` / `2.0.0` |
| `1.0.0` | beta minor | `1.1.0-beta.1` |
| `1.1.0-beta.1` | beta patch | `1.1.0-beta.2` |
| `1.1.0-beta.2` | stable patch | `1.1.0` |

Build number tăng đều, dùng chung cho cả hai kênh. Sparkle so sánh theo build number.
