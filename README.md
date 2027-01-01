# LaptopHN IT Support Toolkit — Nhóm 8

Bộ công cụ PowerShell cục bộ hỗ trợ kỹ thuật viên bàn giao laptop: thu thập cấu hình, phát hiện thay đổi và chuẩn hóa quy trình làm việc. Hướng tới Windows 10/11 và Windows PowerShell 5.1+. Có thể tháo gói hoặc sao chép sang USB/thư mục chia sẻ nội bộ; không cần chạy một lệnh tải từ Internet để mở toolkit.

Toolkit chỉ đọc phần cứng, ứng dụng và pin khi kỹ thuật viên chọn quét. Không tự sửa registry, tự bật/tắt dịch vụ hoặc thay đổi thiết lập hệ thống. Thư mục nguồn có thể chia sẻ; **không đưa `output/` lên GitHub vì có serial, thông tin máy và ứng dụng của thiết bị thật**.

## Cấu trúc hiện tại

```text
laptophn-toolkit/                 # thư mục dự án
├── CHAY.bat                      # mở menu bằng double-click; giữ cửa sổ sau khi thoát
├── run.ps1                       # entry point ngắn, gọi toolkit.ps1
├── toolkit.ps1                   # menu CLI: trước/sau, so sánh, cài app (đang phát triển)
├── config/
│   └── apps.json                 # danh mục ứng dụng mẫu theo 4 gói
├── modules/
│   ├── collector.ps1             # thu thập máy, pin, ứng dụng; xuất JSON và log
│   └── diff.ps1                  # so sánh báo cáo trước/sau; xuất TXT/JSON
├── output/                       # sinh khi chạy, không đưa vào Git
├── .gitignore                     # chặn dữ liệu báo cáo, log, cấu hình cá nhân
└── README.md
```

`templates/`, `installer.ps1`, `kb_errors.json` và kho tri thức Markdown chưa được triển khai.

## Chạy nhanh

Giải nén hoặc sao chép toàn bộ dự án cùng các thư mục con, không chỉ từng tệp `.ps1`.

**Cách 1 — double-click `CHAY.bat`.** Menu mở trong cửa sổ PowerShell. Tệp giữ cửa sổ sau khi thoát nếu chạy bằng double-click, kể cả khi toolkit báo lỗi.

**Cách 2 — PowerShell từ thư mục gốc:**

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\toolkit.ps1
```

Nếu cần cố định thư mục báo cáo, thêm `-PortableRoot "D:\LTHN-Work"` (thư mục phải tồn tại). Tuỳ chọn PowerShell 7 có thể gọi `pwsh -File .\run.ps1`; trên Windows PowerShell 5.1, cách chạy an toàn và ngắn nhất là lệnh trên.

## Dùng menu và so sánh độc lập

- **1 / 2 — Quét Before / After:** nhập mã job (ví dụ `LTHN-2026-0001`), ghi chú tùy chọn. Nếu báo cáo cùng stage đã có, menu hỏi trước khi ghi đè; mặc định giữ nguyên. Kết quả nằm trong `output\<JobCode>\`, gồm JSON, log và XML pin gốc nếu hệ thống tạo được.
- **3 — So sánh:** nhập mã job hoặc đường dẫn `report_before.json`; tool tồn tại cạnh nó sẽ tự nhận `report_after.json`. Có thể chọn lưu `diff_report.txt` hoặc `.json` sau khi xem tóm tắt.
- **4 — Cài đặt:** mới là thông báo **Đang phát triển**; chưa chạy `winget`.
- **0 — Thoát.**

So sánh trực tiếp bằng lệnh, không mở menu:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ". .\modules\diff.ps1; Compare-DeviceReports -BeforePath ".\output\LTHN-2026-0001\report_before.json" -AfterPath ".\output\LTHN-2026-0001\report_after.json""
```

Thêm `-ExportPath ".\output\LTHN-2026-0001\diff_report.txt"` để xuất tệp UTF-8 không BOM; dùng đuôi `.json` để xuất JSON. Đây là khung so sánh, không phải biên bản nghiệm thu đã ký.

## Lộ trình tính năng

| Trạng thái | Hạng mục | Hiện có / còn lại |
|---|---|---|
| Đã viết | `collector.ps1` | `Get-DeviceReport`, `Export-DeviceReport`; thu CPU, RAM, GPU, ổ, BIOS, serial, OS, ứng dụng và pin từ nguồn Windows. Đánh dấu adapter ảo `is_virtual`; lỗi pin đáng chú ý được ghi rõ, không đoán độ chai. |
| Đã viết | `config/apps.json` | Bốn gói dữ liệu, 10 mã `winget` đã đối chiếu manifest công khai. Microsoft 365 Apps for enterprise cần xác nhận giấy phép trước khi tự cài; không có cài lậu. |
| Đã viết | `diff.ps1` | Thay đổi phần cứng và GPU vật lý, ổ thêm/bớt, SMART/Health, cài mới/gỡ app, độ chai pin khi đủ dữ liệu; cảnh báo thiếu dữ liệu. Xuất TXT/JSON. |
| Đã viết | `toolkit.ps1` | Menu CLI Before/After, chọn nguồn so sánh, lưu kết quả; chưa có giao diện đồ họa. |
| Sắp làm | `modules/installer.ps1` | Chọn gói/app, kiểm tra `winget`, xác nhận trước khi cài, ghi log; tôn trọng bản quyền và không tự hardcode kích hoạt. |
| Sắp làm | `config/kb_errors.json` và tài liệu Markdown | Tra lỗi thường gặp và hướng dẫn xử lý cục bộ; tool chưa gọi API hay AI. |
| Sắp làm | `modules/report.ps1` và biên bản | Gộp Before/After, app đã cài, thông tin job nhập tay; xuất HTML/PDF/TXT, mã QR/ticket. Chưa có tích hợp API LTHNShop. |
| Sau đó | `modules/tweaks.ps1` | Preset an toàn, có xác nhận; không tắt Defender hay Windows Update vĩnh viễn. Chưa làm. |

Các hạng mục đã viết đã được rà soát nguồn nhưng **chưa hoàn tất kiểm thử hồi quy lại toàn bộ**: máy thật mới tạo báo cáo bằng phiên bản collector trước khi thêm `is_virtual`, và phiên sửa packaging chưa có capability chạy PowerShell. Trước khi dùng cho khách, hãy làm theo [checklist kiểm thử trên Windows thật](#kiểm-thử-trên-máy-thật).

## Quyền riêng tư và lỗi thường gặp

- `output/`, log, XML pin, cấu hình cá nhân được loại khỏi Git qua `.gitignore`. Vẫn phải kiểm tra nội dung commit: các tệp như JSON cấu hình mẫu hoặc tệp báo cáo đổi tên có thể không bị bộ lọc nhận ra. Đừng dùng `git add -f output`.
- `0x422` khi tạo báo cáo pin: dịch vụ quản lý nguồn/pin bị tắt hoặc không khả dụng. Toolkit **không tự bật dịch vụ**. Kết quả ghi `battery_wear_pct = null`, tiếp tục thu dữ liệu nhóm khác. Nếu cần tra thêm, chỉ đọc trạng thái trước, không tự bật:
  ```powershell
  Get-Service -Name Power
  powercfg /batteryreport /xml /output "$env:TEMP\lthn-battery.xml"
  ```
- `smart_status` rỗng hoặc `battery_wear_pct = null`: chưa đọc được dữ liệu, không có nghĩa là ổ khỏe hay pin đã chai 0%. GPU ảo lỗi được cảnh báo riêng và không tính là GPU vật lý.
- Không có quyền đọc một số nhóm: phần thiếu để trống, xem `notes` trong JSON và log trong `logs/`. Chạy lại có `-Force` hoặc xác nhận ở menu chỉ khi chủ đích ghi đè JSON; bản gốc XML pin và log vẫn giữ tên riêng.

## Kiểm thử trên máy thật

1. Chạy một mã job, chọn ghép Before/After và đối chiếu serial, BIOS, CPU, RAM, GPU, dung lượng ứng dụng với Windows.
2. Thử máy không pin hoặc có lỗi `0x422`, máy không có NVMe; kết quả phải ghi chú, không tự báo khỏe hoặc chai 0%.
3. Quét lại không xác nhận: JSON cũ không đổi. Xác nhận ghi đè: JSON mới, nhưng log/XML cũ vẫn còn.
4. Chạy mục 3 với hai báo cáo thật, kiểm tra phần pin “chưa so sánh được”, adapter ảo không tạo thay đổi GPU vật lý; kiểm tra tệp xuất UTF-8 khi chọn lưu.
5. Kiểm tra đường dẫn dự án có dấu tiếng Việt/khoảng trắng nếu sẽ triển khai qua thư mục chia sẻ.

## Git và phát hành

Nguồn được đóng gói lên `https://github.com/k1lla187/lthn`. Không commit `output/` (dữ liệu máy có thể chứa thông tin nhận dạng thiết bị). Nhánh chính là `main`; khi có thể xác nhận không còn dữ liệu máy thật trong vùng stage, push bằng `git push -u origin main`.

Kỹ thuật viên chỉ chạy code sau khi đã kiểm tra nội dung, không cần tải script từ URL lạ. `.bat` và `-ExecutionPolicy Bypass` chỉ áp dụng cho tiến trình PowerShell được gọi, không đổi ExecutionPolicy toàn hệ thống.
