# Báo cáo kiểm thử qua đêm — LAPTOPHN IT Support Toolkit

Thời điểm kiểm thử (UTC): 2027-01-01 23:34. Môi trường: Windows PowerShell 5.1, trên bản sao làm việc từ commit `e202820`. **Chưa push.** **Cập nhật vòng 2:** đã thử thêm bộ mã hóa nayuki tham chiếu trong thư mục tạm và kiểm chứng đầu đọc với vài ma trận xuất độc lập; vẫn chưa có đầu ra QR từ toolkit đạt giải mã. Không bật QR chưa kiểm chứng; mã nguồn và kết quả 8/8 kiểm thử không đổi. **Cập nhật vòng 3:** SVG trong thư mục tạm dựng từ ma trận nayuki tham chiếu đã giải đúng hai chuỗi thử bằng OpenCV nhưng component Node/nayuki nằm ngoài repo. **Cập nhật vòng 5 (UTC 2027-01-02 ~01:15):** đã thay renderer dở bằng encoder qrcode-generator 1.4.4 MIT (classic ES3 gốc, có license), chạy cục bộ bằng Windows Script Host trong thư mục GUID tạm, rồi dựng vector SVG thuần PowerShell. Đã quét lại độc lập bằng OpenCV trên SVG PS5 và trên SVG nhúng trong một biên bản thử dựng bằng production; chuỗi thật sự giải đúng. Không dùng Node/nayuki, không cài gói, không gọi API/mạng khi mã QR. Đây là sửa tiếp sau khi tiếp tục vòng 5, không phải kết quả của các vòng trước. **Kiểm tra sau khi tự chạy bootstrap (ngày 2026-01-02 theo giờ máy, sau đệm vòng 5):** GitHub `main` vẫn là `e202820`, chưa có các sửa đổi local. Hỏi GitHub đúng file xác nhận dispatcher vẫn truyền `-ReadLine` cho định nghĩa cũ thiếu tham số; chạy lại bản tải về cô lập xác nhận lỗi `A parameter cannot be found that matches parameter name 'ReadLine'`. Đã bổ sung helper mới ngay cạnh dispatcher để tra Reader đúng lexical scope và giữ mocks cũ có chủ đích thiếu `ReadLine` trong test để bắt hồi quy. Test PS5 cuối: 9/9 nhóm, 3841 assertion. Chưa push; bootstrap online không phải bản đã sửa cho tới khi chủ repo tự push. **Tối 2027-01-02 (UTC ~06:50) chạy lại theo yêu cầu:** 9/9 nhóm, 3842 assertion. Các lần tự debug ban đầu của bộ test vòng này vô tình gọi collector thật bằng mã giả dù đầu ra không được ghi; đã xác định các thư mục giả và chỉ xoá các thư mục kiểm thử đó, giữ `output/LTHN-2026-0001` gốc. Chạy lại so sánh chỉ đọc trên Before/After gốc: hardware 0, apps mới/gỡ 0, pin unavailable; file thật không ghi lại. Bộ test có thêm guard đếm thư mục `output/` để bắt lỗi rò fixture. Không nên coi lần test trước là chạy hoàn toàn không chạm phần cứng; lần xác minh sau đã không sinh báo cáo ngoài fixture. Các thử ghi đè/hook spy không giữ lại trong test. Vẫn chưa push, nên GitHub vẫn không có bản sửa local. **Debug 2027-01-02 15:21 theo báo lỗi:** sau ReadLine xuất hiện `Resolve-LthnJobCode` không được nhận trong nested helper. Đã cho `Invoke-LthnMenuStep` khai báo `[CmdletBinding()]` để nhận/chuyển warning; helper nạp collector từ file cạnh `$PSCommandPath` rồi gọi trực tiếp bộ xác thực mới, tránh alias xưa trong global scope. Probe cô lập với resolver global giả ném lỗi cho thấy sửa đạt tới thẩm định và báo `JobCode không hợp lệ` với mã giả, không xuất dữ liệu; test PS5 9/9 nhóm, 3843 assertion. Chưa push; bootstrap GitHub chưa có bản sửa.

## Trạng thái

- **9/9 nhóm kiểm thử hồi quy đạt, 3838 assertion**, mã thoát `0` (chạy trên fixture trong thư mục tạm, không ghi vào dữ liệu thật).
- **QR offline đã phát hành trong HTML:** biên bản chèn SVG v3-L mã hóa `mã job|serial|ngày bàn giao`, tối đa 53 byte UTF-8; SVG/đầu đọc độc lập đạt trên fixture. Có yêu cầu Windows Script Host (có sẵn trên Windows 10/11); không có Node/npm, không gọi shell/mạng. QR không thay thế việc đối chiếu hồ sơ; chưa quét bằng điện thoại vật lý hoặc kiểm in A4.
- **Chưa chạy lại bootstrap online sau thay đổi đêm nay**; nhánh online hiện lấy `run.ps1` và ZIP của `main` trên GitHub, tức bản đã push, không phải các sửa đổi đang nằm cục bộ. Đã bổ sung danh sách kiểm tra gồm modules/qrcode.ps1, modules/qr-classic-runtime.js và vendor/qrcode-classic.js; chưa kiểm thử online từ commit cục bộ.
- Không cài winget thật, không chạy SFC /scannow hay DISM /RestoreHealth thật, không dọn file tạm thật, không gọi Windows Update/powercfg thật; không sửa registry/dịch vụ/Defender, không đổi ExecutionPolicy vĩnh viễn. Không xuất PDF hay gọi API LTHNShop; biên bản chỉ dùng dữ liệu JSON/log và thông tin nhập tay.

## Tệp đã sửa/thêm

- [modules/installer.ps1](<modules/installer.ps1>): ghép đường dẫn log `output\install_logs\<tên>` từng đoạn với `Join-Path`, tránh thư mục ký tự `%SystemDrive%` trong re-run mô phỏng; giữ nguyên lệnh cài và Y/N từng app.
- [toolkit.ps1](<toolkit.ps1>): nạp các module `.ps1` vào scope global để menu gọi được; `Initialize-LthnMenuModules` có thể ghi output/log vào `-PortableRoot` riêng mà vẫn lấy app/KB/mẫu từ gói nguồn; menu 1–3 nhận reader giả lập không chặn bàn phím; menu 3 chỉ gọi so sánh một lần và không bị sai khi reader trả về chuỗi rỗng; chọn 0–7 phân tuyến đúng.
- [modules/report.ps1](<modules/report.ps1>): dựng lại hàm biên bản từ HEAD; hiển thị lồng nhau của diff (RAM, BIOS, GPU/ổ, ứng dụng, pin) thay vì in `System.Object[]`; giữ HTML hóa dữ liệu nhập tay/log/diff; mã QR v3-L đã bật bằng encoder classic cục bộ và SVG vector inline; report đối chiếu đủ các nhóm diff từ kết quả thực, không ép ra định dạng bằng chuỗi.
- [tests/run-tests.ps1](<tests/run-tests.ps1>): bộ kiểm thử PS5 chỉ dùng dữ liệu giả/thư mục tạm, không đọc bàn phím, tự dọn fixture; winget mô phỏng bằng `sort.exe` vô hại để kiểm tra exit khác 0 và nhật ký.
- [README.md](<README.md>): lệnh chạy kiểm thử, mô tả file QR và trạng thái kiểm thử gần nhất.
- [modules/qrcode.ps1](<modules/qrcode.ps1>), [modules/qr-classic-runtime.js](<modules/qr-classic-runtime.js>): adapter offline và mẫu ES3; [vendor/qrcode-classic.js](<vendor/qrcode-classic.js>) cùng [vendor/qrcode-LICENSE.txt](<vendor/qrcode-LICENSE.txt>) là encoder qrcode-generator 1.4.4 MIT, thay Array.from bằng vòng lặp tương đương và bỏ UMD; [vendor/README.txt](<vendor/README.txt>) ghi nguồn.
- [toolkit.ps1](<toolkit.ps1>) và [run.ps1](<run.ps1>): khởi tạo/đối chiếu ZIP có thành phần QR mới.

## Kiểm thử đã chạy

| Nhóm | Kết quả / bằng chứng |
|---|---|
| Cú pháp PS5, JSON và danh mục | **PASS** — parser PowerShell 5.1 cho PowerShell và config; đọc danh mục 4 gói, 10 app. |
| KB offline | **PASS** — đọc 12 mục; tra `0x422` và `wifi` mỗi từ khóa trả 1 mục; định dạng giữ mã lỗi. |
| Catalog/chọn app | **PASS** — chọn lẻ, chọn gói, khử trùng, từ chối mã sai; kết quả không có winget thật trên máy thử. |
| Cài đặt mô phỏng | **PASS** — chọn gói `g1`, Y món đầu, N các món sau: chỉ một tiến trình `sort.exe` mô phỏng, exit 1 thành công như kỳ vọng của trường hợp lỗi; một START, có EXIT. Huỷ đầu vào và chọn N không gọi mô phỏng. |
| Dọn tạm/repair | **PASS** — file tạm giả (cùng file gần/đệ quy) không bị xoá trong dry-run; từ chối SFC/DISM qua N hoặc thiếu Confirm, DryRun không chạy tiến trình; log nằm dưới thư mục tạm kiểm thử. |
| Diff | **PASS** — dữ liệu giả trước/sau: RAM 16→32 GB, BIOS F.01→F.02, app thêm có mặt; pin trước null thì `unavailable`, không gán 0%; không ghi vào output gốc. |
| Biên bản HTML | **PASS** — A4/Times New Roman; mã job/serial/After/diff/log được chèn; mã hóa nhập tay/log/diff; N giữ, Y ghi đè; một SVG inline kín khung 37×37 mô-đun gồm 4 mô-đun trắng mỗi phía; đối chiếu đủ 841 ô với encoder cục bộ. |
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
- Thay phần dựng QR tự viết (sai độ dài trường byte, chưa phát hành) bằng encoder gốc qrcode-generator 1.4.4. Adapter dùng WSH và files GUID tạm; chỉ chấp nhận lưới nhị phân kích thước phù hợp. Không chạy online khi render. Nếu thiếu helper/assets hoặc WSH thất bại, báo lỗi thay vì chèn QR rỗng.
- Bộ kiểm thử sửa kỳ vọng mô phỏng (g1 có 5 món đã chọn nên cần 5 câu trả lời, `sort.exe` trả exit 1), không nới điều kiện kiểm tra hành vi sang gọi ứng dụng thật.

## Kiểm tra dữ liệu collector gốc hiện có (không sửa)

Có sẵn dữ liệu collector máy thật trong `output/LTHN-2026-0001/` bị Git bỏ qua; không đưa dữ liệu thô/serial lên Git. Chạy lại so sánh thực từ JSON hiện có cho kết quả không thay đổi ở mục được theo dõi; pin `unavailable`; cảnh báo pin `0x422`, SMART của ổ Micron chưa đọc được, adapter ảo báo Error. So sánh không tạo file hoặc mở lại báo cáo gốc.

## Chưa đạt / cần quyết định trước khi dùng khách

1. **QR:** mục 5 đã được triển khai và bật cho biên bản HTML offline; chi tiết kiểm chứng bên dưới. Các prototype ma trận tùy viết ở thư mục tạm là thất bại trước đó, **không** được phát hành; lỗi cũ ở bit length/dựng ma trận không dùng nữa. Phát hành hiện tại dùng encoder qrcode-generator gốc theo giấy phép MIT, adapter ES3+WSH chạy cục bộ trong thư mục GUID tạm; module exact v3-L byte mode (không boost lên M), SVG vector một path với vùng trắng 4 mô-đun. Đầu đọc OpenCV 5.0.0 độc lập đọc đúng `abc` và `LTHN-2026-0001|9S717F512025ZL5000284|2027-01-02` từ chính tệp SVG do `New-LthnQrSvg` PS5 tạo trong vòng 5. Biên bản thử do `New-LthnHandoverReport` tạo (fixture tạm, không gửi dữ liệu thật vào test) có một SVG inline giải đúng `LTHN-2026-9001|TEST-SN-001|2027-01-02`; chấm đủ 841 ô khớp ma trận encoder Node gốc, 0 khác biệt. Hình học inline được so lại trong bộ PS5: 3838 assertion đạt (gồm kiểm từng đoạn tô đậm của SVG với ma trận encoder cho `abc`, `hồ sơ`, `a"b` và chuỗi job). Đã kiểm thêm điểm cuối mềm sau đó: một số fixture SVG thực tế sinh bởi PS5 đọc lại đúng Unicode `hồ sơ` (UTF8), `a"b`, `a<b>&` và chuỗi job 52 byte qua OpenCV; tham chiếu Python qrcode sinh cùng ma trận cho các chuỗi tiêu điểm (0 khác biệt). Adapter raster vận chuyển văn bản dạng UTF8 trực tiếp, không dùng JSON để giữ nguyên dữ liệu; bộ chuyển byte nhỏ của encoder classic được sửa để mã hóa đa byte BMP (license MIT giữ nguyên), không đổi parity/mask. WSH vẫn là yêu cầu tuỳ chọn của feature báo cáo; khi lỗi sẽ không phát hành ảnh QR nửa vời. Giới hạn còn lại: QR đối chiếu 3 trường, không chứa toàn bộ biên bản, tối đa 53 byte UTF-8; chưa có quét điện thoại vật lý hay in A4/Times thực tế/dữ liệu thật; không có PDF/API LTHNShop.
2. **Thao tác thật/online:** chưa xác nhận winget/SFC/DISM/cleanup/powercfg/Windows Update hoạt động trên máy đích; chúng bị cấm hoặc không nên chạy trong kiểm thử tự động này. Online từ `main` chỉ chứa thay đổi đã push trước đó; cũng không thể xác nhận thay đổi local được bootstrap cho đến khi chủ repo tự push và kiểm tra lại.
3. **Biên bản:** HTML kiểm chứng bằng fixture; chưa in thử A4/Times trên máy đích hay qua trình duyệt/PDF. Không có xuất PDF tự động. Report chưa nhập dữ liệu thủ công LTHNShop; chức năng hiện có là trường nhập tay (khách hàng, điện thoại, nhận máy, ghi chú, ngày), không có tích hợp API. QR đối chiếu đã bật trong biên bản HTML; in/chữ trên máy đích vẫn cần kiểm tra bằng mắt.
4. HTML có diff dạng chuỗi nhãn/giá trị; chất lượng trình bày bảng diff và thông báo thiếu dữ liệu cần rà bằng mắt trước khi dùng khách.

## Phát hành

Thay đổi được commit **cục bộ** (không push). Kiểm tra lại bằng `git status` và `git log -1` trước khi tự phát hành. Khi muốn đưa lên GitHub, chủ repo tự chạy:

```powershell
git push origin main
```

Không thêm `output/`, log hay XML báo cáo pin vào commit; các tệp này nằm trong danh sách bỏ qua của Git.
