# Phát hành Graph

Graph dùng **một repo**: [`duongductrong/Graph`](https://github.com/duongductrong/Graph) chứa source, CI, tag, GitHub Release và DMG. `appcast.xml` trên `master` là source of truth; Sparkle đọc bản đã phát hành trên nhánh `updates` của cùng repo.

- Feed: `https://raw.githubusercontent.com/duongductrong/Graph/updates/appcast.xml`
- DMG: `https://github.com/duongductrong/Graph/releases/download/vX.Y.Z/Graph-X.Y.Z.dmg`
- Bundle ID `com.trongduong.graph` và Sparkle public key phải giữ ổn định sau bản phát hành đầu tiên.
- Repo phải **public** trước release thật để người dùng tải DMG và Sparkle đọc feed. Chỉ đổi visibility sau khi kiểm tra source và git history không chứa bí mật/asset thiếu quyền phân phối.

## CI trên source repo

`.github/workflows/ci.yml` chạy trên PR và push `master`/`beta`: XcodeGen drift check, Swift tests, unsigned Release build, release-tool tests, website typecheck/build. Nó chạy từ checkout sạch, không dùng secret, package sibling hay signing identity. Dùng job `verify` của CI làm required status cho PR sau khi workflow chạy thành công.

`.github/workflows/release.yml` gọi lại CI trước mọi release hoặc dry-run. Push thường không kích hoạt release job. Release tự động chỉ chạy khi tiêu đề commit bắt đầu bằng `release(patch):`, `release(minor):`, `release(major):` hoặc dạng `-beta`; cũng có thể chạy thủ công bằng **Actions → Release → Run workflow**.

## Thiết lập một lần

1. Cài Xcode 26, `gh`, `xcodegen`, `create-dmg`; clone repo và chạy `xcodegen generate`.
2. Workflow chỉ cấp `contents: write` cho job release; job kiểm chứng dùng `contents: read`. Nếu bảo vệ `master`/`beta`, cấu hình bot release được phép push commit và tag; CI release dùng `git push --atomic`.
3. Local: `./release setup` tạo `.env.release` bị gitignore, ghi `GRAPH_UPDATE_FEED_URL` và Sparkle public key vào `project.yml` và Xcode project. Kiểm tra diff rồi commit hai file. `.env.release.example` liệt kê tùy chọn ký/notarize; không commit private key.
4. CI release thật cần `DEVELOPER_ID_P12`, `DEVELOPER_ID_P12_PASSWORD`, `SPARKLE_PRIVATE_KEY` và **một** bộ notarization: `APPLE_ID` + `APPLE_TEAM_ID` + `APPLE_APP_SPECIFIC_PASSWORD` (cùng thông tin như manual), hoặc `ASC_API_KEY_P8` + `ASC_API_KEY_ID` + `ASC_API_ISSUER_ID`. Nếu cấu hình Apple ID thì dùng bộ đó trước. Không điền thiếu một phần của bộ. `GRAPH_SIGN_IDENTITY` và `XCODE_VERSION` là variables tùy chọn.
5. Chạy `./release doctor` sau khi repo public; feed thiếu trước release đầu tiên là trạng thái hợp lệ. Chạy `./release test` để kiểm release tooling.

## Điền secrets nhanh bằng GitHub CLI (không cần ASC)

Keychain profile như `lensformac-notary` nằm trên Mac, không tự có trên runner. CI dùng cùng Apple ID, Team ID và app-specific password; không dùng mật khẩu đăng nhập Apple Account. Xem [Apple notarization authentication](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow/).

Đổi hai đường dẫn file bên dưới thành file của bạn. Các lệnh không truyền `--body` sẽ hỏi giá trị secret, nên không cần gõ mật khẩu vào command history. Xem [gh secret set](https://cli.github.com/manual/gh_secret_set).

```bash
# Certificate Developer ID Application + private key, đã export thành .p12.
base64 -i "/absolute/path/DeveloperID.p12" | gh secret set DEVELOPER_ID_P12 -R duongductrong/Graph

# Dán từng giá trị khi CLI hỏi:
gh secret set DEVELOPER_ID_P12_PASSWORD -R duongductrong/Graph
gh secret set APPLE_ID -R duongductrong/Graph
gh secret set APPLE_TEAM_ID -R duongductrong/Graph
gh secret set APPLE_APP_SPECIFIC_PASSWORD -R duongductrong/Graph

# File export của cặp khóa Sparkle hiện tại của Graph, giữ nguyên nội dung.
gh secret set SPARKLE_PRIVATE_KEY -R duongductrong/Graph < "/absolute/path/sparkle_private_key.txt"

# Chỉ liệt kê tên secrets, không in giá trị:
gh secret list -R duongductrong/Graph
```

Nếu khóa Sparkle đang ở Keychain, export khóa hiện tại bằng `scripts/release/sparkle-tool.sh generate_keys -x /path/outside/repo/sparkle_private_key.txt`; không tạo cặp khóa mới. Khi dùng CI, chỉ đặt tên Keychain profile vào secret là không đủ.

## Dry run

`./release dry-run stable patch` hoặc workflow dispatch với `dry_run=true` build và đóng DMG nhưng **không** đẩy tag, GitHub Release hay feed. Dry run không yêu cầu secrets; signing ad-hoc và placeholder update signature chỉ dùng cho kiểm thử.

## Release thật

Lần phát hành đầu dùng `./release ship stable 1.0.0` (hoặc nhập version `1.0.0` trong workflow dispatch), để sử dụng release notes đã chuẩn bị trong `release-notes/1.0.0.md`. Các bản tiếp theo dùng `./release ship stable patch` hoặc workflow dispatch với bump tương ứng. Cùng một script `scripts/release/release.sh` thực hiện:

1. Preflight: sạch tree, đúng nhánh, không đi sau `origin`, version/feed/key hợp lệ.
2. Tăng version và build number; archive universal, ký Developer ID, notarize và staple DMG.
3. Ký Sparkle EdDSA, tạo release notes, `CHANGELOG.md`, thêm item vào `appcast.xml`.
4. Commit `chore(release): vX.Y.Z`, tạo annotated tag và push **cả commit lẫn tag** vào `duongductrong/Graph`.
5. Tạo GitHub Release bằng tag đã push (`--verify-tag`), upload DMG, kiểm size và URL tải công khai.
6. Đồng bộ `appcast.xml` sang nhánh `updates` **sau cùng**. Release đầu tiên tạo nhánh đó từ commit đã push; các lần sau chỉ update file feed ở nhánh này. Như vậy feed không trỏ tới DMG chưa có.
7. `./release verify X.Y.Z` xác nhận appcast, DMG, chữ ký, notarization và version.

Không chạy local và CI đồng thời cho cùng version. Không xóa hoặc thay DMG đã phát hành; nếu release lỗi, tăng version/build mới.

## Khôi phục khi lỗi

- Trước commit/tag: sửa nguyên nhân rồi chạy lại. Dry run tự hoàn nguyên project/version.
- Push bị từ chối: `git pull --rebase`, giải quyết xung đột `appcast.xml`, cập nhật tag local theo commit đã sửa, rồi push atomic. Không tạo GitHub Release trước khi tag remote đúng.
- Tag đã push nhưng upload lỗi: chạy `scripts/release/github-release.sh --version X.Y.Z --dmg build/release/Graph-X.Y.Z.dmg`, rồi `scripts/release/sync-appcast.sh`.
- DMG có rồi nhưng feed chưa: chạy `./release sync`; lệnh kiểm DMG mới nhất phải truy cập công khai trước khi update nhánh `updates`.
- Feed đã publish sai: commit bản sửa `appcast.xml` lên source, sau đó `./release sync`. Không sửa trực tiếp nhánh `updates` và không tái dùng tag.
