# Quy tắc LaptopHN IT Support Toolkit

Áp dụng cho mọi phiên hỗ trợ dự án (DeepSeek Harness, Cursor, Copilot, Cline); chỉ rõ nguyên nhân khi cần điều chỉnh, không bỏ qua luật.

## Môi trường
- Windows PowerShell 5.1+, tương thích Windows 10/11. Không dùng cú pháp/cách gọi chỉ có ở PowerShell 7+.

## Chống lặp debug và đốt token
- Tối đa **2 lần sửa** cho cùng một lỗi; mỗi lần xác minh bằng phép thử nhỏ nhất chứng minh lỗi hết, không thêm sửa phụ cho cùng lỗi. Vẫn kẹt hoặc cần lần thứ 3 thì **dừng sửa ngay**, ghi vào mục **Blocker** trong báo cáo công việc gần nhất: lỗi, lỗi hiện tại, 2 lần đã sửa, đã kiểm gì và cần gì để tiến tiếp; không đánh dấu xong.
- Không đọc lại nguyên file lớn hay in full log/diff. Đọc theo phạm vi nhỏ hoặc grep; giới hạn ngữ cảnh, bỏ phần thừa. Output dài luôn pipe qua `Select-Object -Last 20`. Không lặp lại đoạn log/diff đã có.
- **Không tự viết/sửa thuật toán QR từng bit/mask.** Chỉ dùng thư viện/encoder giấy phép MIT có sẵn; trích dẫn bản quyền và giấy phép.

## Cô lập test tuyệt đối
- Mọi test chạy trong thư mục tạm (cô lập, nguồn/đích/xác minh là fixture tạm). Mock toàn bộ collector, registry, `powercfg`, winget, SFC và DISM; không phát lệnh thật tới các thành phần này.
- Không để rò collector thật tạo thư mục rác hay sửa dữ liệu thật trên máy. Spy/mock phải chặn ở ranh giới thật, ghi nhận đối số và kiểm chứng không có lời gọi thật; chỉ PASS test chứng minh chính nó, không chứng minh lỗi đã hết.

## An toàn và Git
- Không tắt Windows Defender hay Windows Update vĩnh viễn; không đổi Execution Policy vĩnh viễn. Không sửa registry/dịch vụ vĩnh viễn; thao tác hệ thống thật chỉ khi có yêu cầu và phạm vi rõ ràng, không trong test.
- Không đọc, sửa hay commit `output/`, `*.log`, hoặc XML báo cáo pin. Không commit dữ liệu máy khách hay tạo mock bằng dữ liệu thật.
- Không tự ý `git push` khi chưa được yêu cầu; chỉ commit local sạch. Chỉ stage tệp thay đổi, không `git add -f output`; kiểm `git diff --cached --stat` trước commit và `git status` sau.
