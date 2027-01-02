# LaptopHN IT Support Toolkit — Nhóm 8

Bộ công cụ PowerShell cục bộ hỗ trợ kỹ thuật viên bàn giao laptop: thu thập cấu hình, phát hiện thay đổi và chuẩn hóa quy trình làm việc. Hướng tới Windows 10/11 và Windows PowerShell 5.1+. Có thể tháo gói hoặc sao chép sang USB/thư mục chia sẻ nội bộ; không cần chạy một lệnh tải từ Internet để mở toolkit.

Toolkit chỉ đọc phần cứng, ứng dụng và pin khi kỹ thuật viên chọn quét. Không tự sửa registry, tự bật/tắt dịch vụ hoặc thay đổi thiết lập hệ thống. Thư mục nguồn có thể chia sẻ; **không đưa `output/` lên GitHub vì có serial, thông tin máy và ứng dụng của thiết bị thật**.

Toolkit hỗ trợ kỹ thuật viên thu thập cấu hình, so sánh thay đổi, tra lỗi ngoại tuyến và tạo biên bản bàn giao. Không tự sửa registry, không tự bật/tắt dịch vụ, Defender hay Windows Update. Dữ liệu báo cáo và log nằm trong `output/`, không đưa lên Git.

## Chạy nhanh

**Offline (khuyến nghị):** giải nén toàn bộ dự án cùng các thư mục con, sau đó double-click [CHAY.bat](<CHAY.bat>) hoặc chạy:
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\run.ps1
```
Các chức năng cục bộ đọc [apps.json](<config/apps.json>) và [kb_errors.json](<config/kb_errors.json>), không gọi mạng.

**Online:** từ Windows PowerShell mở sẵn, chạy lệnh công khai trong [run.ps1](<run.ps1>) nhánh `main`:
```powershell
irm https://raw.githubusercontent.com/k1lla187/lthn/main/run.ps1 | iex
```
Bootstrap tải ZIP nguồn GitHub, kiểm tra tệp bắt buộc, thay `%TEMP%\lthn-toolkit` rồi mở toolkit trong cửa sổ mới. Không thay ExecutionPolicy lưu lâu dài. Khi lỗi mạng, script báo lỗi; có thể tải ZIP thủ công mà vẫn dùng offline. Cần kết nối GitHub để dùng cách online; bản mới chỉ có trên `main` sau khi push.

## Menu 0–7

| Mục | Thao tác | Ghi chú |
|---|---|---|
| 1 / 2 | Quét Before / After | Hỏi mã job; không ghi đè báo cáo cũ nếu chưa xác nhận. |
| 3 | So sánh Before / After | So sánh hai báo cáo thật; lưu diff JSON hoặc TXT. |
| 4 | Cài phần mềm bằng winget | Chọn gói `g1`…`g4` hoặc danh sách `a1,a3`; hỏi Y/N từng mục. Lệnh `winget install --id ID -e --accept-package-agreements --accept-source-agreements`; ghi `install_log.txt` theo job hoặc `output/install_logs/` nếu không có job. Không có winget thì hướng dẫn, không cài gì. |
| 5 | Kiểm tra, dọn tạm an toàn | Dọn tệp tạm cũ trong `%TEMP%`/`Windows\Temp` từng tệp có xác nhận, không duyệt thư mục con. SFC và DISM `/RestoreHealth` phải xác nhận riêng. Mở Windows Update/Device Manager hoặc xuất báo cáo pin HTML theo job. Không tắt dịch vụ hay sửa registry. |
| 6 | Tra cứu sự cố | Tìm theo mã lỗi, tiêu đề, triệu chứng/từ khóa trong KB offline; `L` xem toàn bộ, Enter thoát. |
| 7 | Biên bản bàn giao | Nhập tay khách hàng, điện thoại, tiếp nhận, ghi chú sửa chữa và ngày bàn giao `yyyy-MM-dd` (Enter để dùng hôm nay); ghép Before/After/diff, log đã lưu và SVG QR cục bộ. In bản A4 bằng trình duyệt; chưa có API LTHNShop hay xuất PDF tự động. |
| 0 | Thoát | |

> **QR offline:** mục 7 nhúng SVG QR đối chiếu theo dạng `mã job|serial|ngày bàn giao` (tối đa 53 byte UTF-8), phát bằng Windows Script Host đi kèm và encoder classic gốc theo MIT (xem [vendor/README.txt](<vendor/README.txt>)); không cần Node/npm hay mạng. Fixture SVG và biên bản đã được quét lại bằng OpenCV trong phát triển; dữ liệu máy khách thật không đưa vào kiểm thử. Cần rà in A4/Times trên máy đích; không có xuất PDF tự động hay API LTHNShop.

## Phạm vi và kiểm thử

- Chỉ ghi báo cáo, biên bản và log dưới `output/`; không đưa dữ liệu máy khách thật vào Git. Thêm `-PortableRoot "D:\LTHN-Work"` khi chạy toolkit để chọn thư mục dự án có sẵn khác.
- Bộ kiểm thử hồi quy PS5: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\run-tests.ps1`. Gần nhất: **9/9 nhóm đạt, 3843 kiểm tra** trên PS5; gồm cú pháp, JSON/KB, mock winget/log, dry-run, diff giả, menu 0–7, UTF-8 tiếng Việt/dấu ngoặc trong QR, và biên bản có SVG inline đối chiếu với ma trận native. Chưa cài winget thật, chưa chạy dọn tạm/SFC/DISM/Windows Update/powercfg thật; online không kiểm trọn từ commit cục bộ. Không có xuất PDF tự động hay tích hợp API LTHNShop.
- Trước khi giao khách, mở `CHAY.bat`; kiểm tra tra lỗi 6; xem danh mục 4 và thử một app sau khi xem lệnh; thử các thao tác không hủy tệp quan trọng ở 5; chọn 7 với một job giả, in A4 Times và rà dữ liệu. Các file trong `output/` bị `.gitignore` loại trừ.
- Nếu thiếu dữ liệu pin/SMART, báo cáo giữ trống hoặc ghi không đo được; không suy luận 0% hoặc ổ khỏe. Lỗi `0x422` của `powercfg` không tự sửa; không tự bật dịch vụ.

## Tệp dự án

```text
CHAY.bat                    mở menu trên Windows
run.ps1                     chạy offline hoặc bootstrap bản online
toolkit.ps1                 menu 0–7
config/apps.json            gói, ứng dụng, WingetId
config/kb_errors.json       KB lỗi laptop
modules/collector.ps1      thu thập máy và ghi báo cáo Before/After
modules/diff.ps1            so sánh báo cáo
modules/installer.ps1       danh mục cài đặt và kiểm tra winget
modules/tweaks.ps1          dọn tệp tạm, xác nhận SFC/DISM, mở chẩn đoán
modules/kb.ps1              đọc và tìm KB
modules/report.ps1          đọc dữ liệu, tạo biên bản với SVG QR đối chiếu
modules/qrcode.ps1          chạy encoder QR cục bộ qua Windows Script Host
modules/qr-classic-runtime.js mẫu ES3 chạy mã QR trong WSH
vendor/qrcode-classic.js    encoder qrcode-generator (MIT), dùng nội bộ
vendor/qrcode-LICENSE.txt   giấy phép thành phần QR
templates/handover.html     mẫu biên bản bàn giao A4 Times
.github/workflows/ci.yml    kiểm tra cú pháp PowerShell/JSON
```

## Quyền riêng tư, lỗi dữ liệu và phát hành

- Báo cáo collector giữ dữ liệu máy thật trước/sau; diff chỉ báo thay đổi và cảnh báo dữ liệu thiếu. Khi đưa báo cáo cho khách, rà nội dung và log cài đặt trước khi in.
- `output/` bị loại khỏi Git theo [.gitignore](<.gitignore>); không dùng `git add -f output`. Mã nguồn và mẫu được đóng gói tại `https://github.com/k1lla187/lthn`, nhánh `main`.
