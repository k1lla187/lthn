# Báo cáo kiểm thử qua đêm — LAPTOPHN IT Support Toolkit

Thời điểm kiểm thử (UTC): 2027-01-01 23:34. Môi trường: Windows PowerShell 5.1, trên bản sao làm việc từ commit `e202820`. **Chưa push.** **Cập nhật vòng 2:** đã thử thêm bộ mã hóa nayuki tham chiếu trong thư mục tạm và kiểm chứng đầu đọc với vài ma trận xuất độc lập; vẫn chưa có đầu ra QR từ toolkit đạt giải mã. Không bật QR chưa kiểm chứng; mã nguồn và kết quả 8/8 kiểm thử không đổi. **Cập nhật vòng 3:** trong phòng thử tạm, SVG được PowerShell dựng từ ma trận của bộ mã hóa nayuki tham chiếu đã giải đúng `abc` và chuỗi job giả `LTHN-2026-0001|9S717F512025ZL5000284|2027-01-02` bằng OpenCV khi raster hóa từ chính tọa độ SVG. Thành phần Node/nayuki nằm ngoài repo, không được đóng gói hoặc gọi trong toolkit; đây là thử nghiệm tham chiếu, chưa phải QR phát hành từ sản phẩm. Renderer thuần PowerShell vẫn chưa qua đầu đọc độc lập nên không bật QR.

## Trạng thái

- **8/8 nhóm kiểm thử hồi quy đạt, 105 assertion**, mã thoát `0` (chạy trên fixture trong thư mục tạm, không ghi vào dữ liệu thật).
- **Mã QR offline chưa xong:** chưa có SVG QR hoặc QR quét được từ toolkit; biên bản ghi rõ *“QR chưa phát hành.”* Không đưa mã chưa qua đầu đọc độc lập vào HTML.
- **Chưa chạy lại bootstrap online sau thay đổi đêm nay**; nhánh online hiện lấy `run.ps1` và ZIP của `main` trên GitHub, tức bản đã push, không phải các sửa đổi đang nằm cục bộ. `run.ps1` không sửa qua đêm.
- Không cài winget thật, không chạy SFC /scannow hay DISM /RestoreHealth thật, không dọn file tạm thật, không gọi Windows Update/powercfg thật; không sửa registry/dịch vụ/Defender, không đổi ExecutionPolicy vĩnh viễn. Không xuất PDF hay gọi API LTHNShop; biên bản chỉ dùng dữ liệu JSON/log và thông tin nhập tay.

## Tệp đã sửa/thêm

- [modules/installer.ps1](<modules/installer.ps1>): ghép đường dẫn log `output\install_logs\<tên>` từng đoạn với `Join-Path`, tránh thư mục ký tự `%SystemDrive%` trong re-run mô phỏng; giữ nguyên lệnh cài và Y/N từng app.
- [toolkit.ps1](<toolkit.ps1>): nạp các module `.ps1` vào scope global để menu gọi được; `Initialize-LthnMenuModules` có thể ghi output/log vào `-PortableRoot` riêng mà vẫn lấy app/KB/mẫu từ gói nguồn; menu 1–3 nhận reader giả lập không chặn bàn phím; menu 3 chỉ gọi so sánh một lần và không bị sai khi reader trả về chuỗi rỗng; chọn 0–7 phân tuyến đúng.
- [modules/report.ps1](<modules/report.ps1>): dựng lại hàm biên bản từ HEAD; hiển thị lồng nhau của diff (RAM, BIOS, GPU/ổ, ứng dụng, pin) thay vì in `System.Object[]`; giữ HTML hóa dữ liệu nhập tay/log/diff; bộ render QR chưa xác minh được đã vô hiệu hóa, chưa phát hành mã QR.
- [tests/run-tests.ps1](<tests/run-tests.ps1>): bộ kiểm thử PS5 chỉ dùng dữ liệu giả/thư mục tạm, không đọc bàn phím, tự dọn fixture; winget mô phỏng bằng `sort.exe` vô hại để kiểm tra exit khác 0 và nhật ký.
- [README.md](<README.md>): lệnh chạy kiểm thử và trạng thái QR chưa phát hành/kiểm thử gần nhất.

## Kiểm thử đã chạy

| Nhóm | Kết quả / bằng chứng |
|---|---|
| Cú pháp PS5, JSON và danh mục | **PASS** — parser PowerShell 5.1 cho PowerShell và config; đọc danh mục 4 gói, 10 app. |
| KB offline | **PASS** — đọc 12 mục; tra `0x422` và `wifi` mỗi từ khóa trả 1 mục; định dạng giữ mã lỗi. |
| Catalog/chọn app | **PASS** — chọn lẻ, chọn gói, khử trùng, từ chối mã sai; kết quả không có winget thật trên máy thử. |
| Cài đặt mô phỏng | **PASS** — chọn gói `g1`, Y món đầu, N các món sau: chỉ một tiến trình `sort.exe` mô phỏng, exit 1 thành công như kỳ vọng của trường hợp lỗi; một START, có EXIT. Huỷ đầu vào và chọn N không gọi mô phỏng. |
| Dọn tạm/repair | **PASS** — file tạm giả (cùng file gần/đệ quy) không bị xoá trong dry-run; từ chối SFC/DISM qua N hoặc thiếu Confirm, DryRun không chạy tiến trình; log nằm dưới thư mục tạm kiểm thử. |
| Diff | **PASS** — dữ liệu giả trước/sau: RAM 16→32 GB, BIOS F.01→F.02, app thêm có mặt; pin trước null thì `unavailable`, không gán 0%; không ghi vào output gốc. |
| Biên bản HTML | **PASS** — A4/Times New Roman; mã job/serial/giá trị After/danh sách diff/log được chèn; ký tự HTML nhập tay/log/diff được mã hóa; N giữ bản cũ, Y ghi đè; thông báo QR chưa phát hành và không có `<svg>`; payload chuỗi job/serial/ngày trả về nhưng chưa dùng để phát hành QR. |
| Log cài đặt mô phỏng | **PASS** — thêm trường hợp `a1`, Y, không mã job: một log `STATUS=failed` từ `sort.exe` nằm dưới `output/install_logs` của fixture; không gọi winget thật. |
| Menu 0–7 | **PASS** — nạp hàm global sau init; với mocks kiểm tra route 1–7, mã job sai ở 4 không gọi handler, 0 thoát, lựa chọn sai không thoát. Đã chạy thêm thử KB menu với chuỗi nhập mô phỏng và `-PortableRoot` output tạm; không chạy collector/export hay tray thao tác thật. |

Lệnh chạy lại test (không cần mạng; không tự cài gì):
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\run-tests.ps1
```

## Lỗi đã xử lý trong đêm

- Nạp `Import-Module *.ps1` không đưa hàm menu ra global; thay bằng wrapper module nạp script `.ps1`, có giữ đường dẫn nguồn để tìm config/mẫu khi output nằm thư mục tạm.
- `Invoke-LthnMenuStep` gọi `Invoke-LthnMenuCollect`/`Invoke-LthnMenuCompare` với `-ReadLine` nhưng hai hàm chưa nhận tham số này; đã bổ sung và chuyển nhập liệu qua reader được truyền vào.
- Trả về từ menu bị PowerShell pipeline đếm thiếu khi `Read-LthnMenuLine` trả chuỗi rỗng; đã bắt rỗng thành boolean tường minh, phân biệt `$null` thật.
- HTML diff mới ở mức chuyển `PSCustomObject`/mảng thành chuỗi đệ quy, không còn in kiểu `System.Object[]`; ghi chú/customer/log HTML-encode.
- Bổ sung nhánh không mã job (một log có EXIT/STATUS), sửa ghép `Join-Path` cho log cài đặt. Gọi truy vấn winget hiện có (`winget --version`/`--info`) có thể ghi cache dưới thư mục ký tự `%SystemDrive%` trong repo; em đã xác định bằng assertion cache xuất hiện **trước** khi nhập mục mô phỏng. Đã dọn đúng thư mục rác đó, không can thiệp cache `C:\Windows\System32\sort.exe` hay hệ thống. Đây là tác dụng phụ của truy vấn winget ngoài fixture cần xử lý riêng nếu muốn kiểm thử hoàn toàn không ghi ngoài thư mục tạm.
- Bộ kiểm thử sửa kỳ vọng mô phỏng (g1 có 5 món đã chọn nên cần 5 câu trả lời, `sort.exe` trả exit 1), không nới điều kiện kiểm tra hành vi sang gọi ứng dụng thật.

## Kiểm tra dữ liệu collector gốc hiện có (không sửa)

Có sẵn dữ liệu collector máy thật trong `output/LTHN-2026-0001/` bị Git bỏ qua; không đưa dữ liệu thô/serial lên Git. Chạy lại so sánh thực từ JSON hiện có cho kết quả không thay đổi ở mục được theo dõi; pin `unavailable`; cảnh báo pin `0x422`, SMART của ổ Micron chưa đọc được, adapter ảo báo Error. So sánh không tạo file hoặc mở lại báo cáo gốc.

## Chưa đạt / cần quyết định trước khi dùng khách

1. **QR:** nhiều vòng chỉnh dựng ma trận/bit/mask đã được thử có giới hạn nhưng đầu ra PowerShell không khớp mã v3-L mẫu đã kiểm chứng bằng OpenCV; không được coi các thử nghiệm đó là một đầu đọc thành công. Chưa có mã QR phát hành; không coi mục 5 của yêu cầu là hoàn thành. Template vẫn giữ vị trí SVG ở CSS, report hiện có cảnh báo đối chiếu thủ công. Cần dùng khối dựng đã kiểm chứng và kiểm tra đầu đọc độc lập trước khi bật. **Bổ sung sau vòng tiếp theo:** đã dựng thêm prototype ma trận QR v3-L ở thư mục tạm, thử đối chiếu ma trận từ bộ mã hóa qrcode/OpenCV; prototype chỉ ghi đủ 440 bit nhưng hàng/chế độ mask còn lệch, chưa tạo SVG hoặc raster được chấm điểm giải mã thành công từ đầu ra prototype. Không đưa prototype vào toolkit, không chạy lại đầu đọc trên QR phát hành vì không có QR phát hành. Các vòng thử QR dừng ở đây, không chạy vô hạn.
2. **Thao tác thật/online:** chưa xác nhận winget/SFC/DISM/cleanup/powercfg/Windows Update hoạt động trên máy đích; chúng bị cấm hoặc không nên chạy trong kiểm thử tự động này. Online từ `main` chỉ chứa thay đổi đã push trước đó; cũng không thể xác nhận thay đổi local được bootstrap cho đến khi chủ repo tự push và kiểm tra lại.
3. **Biên bản:** HTML kiểm chứng bằng fixture; chưa in thử A4/Times trên máy đích hay qua trình duyệt/PDF. Không có xuất PDF tự động. Report chưa nhập dữ liệu thủ công LTHNShop; chức năng hiện có là trường nhập tay (khách hàng, điện thoại, nhận máy, ghi chú, ngày), không có tích hợp API. Kiểm tra vòng cuối vẫn chưa bật QR.
4. HTML có diff dạng chuỗi nhãn/giá trị; chất lượng trình bày bảng diff và thông báo thiếu dữ liệu cần rà bằng mắt trước khi dùng khách.

## Phát hành

Thay đổi được commit **cục bộ** (không push). Kiểm tra lại bằng `git status` và `git log -1` trước khi tự phát hành. Khi muốn đưa lên GitHub, chủ repo tự chạy:

```powershell
git push origin main
```

Không thêm `output/`, log hay XML báo cáo pin vào commit; các tệp này nằm trong danh sách bỏ qua của Git.
