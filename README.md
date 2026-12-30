# Bài tập 5: Cuộc chiến Cảnh báo: Grafana Alerts vs Alertmanager

* **Môn học:** [BE-105] DevOps
* **Session:** 14 - Tạo dashboard với Grafana
* **Học viên:** sonledev

## Kết luận

**Ủng hộ System Architect: giữ Prometheus + Alertmanager làm hệ thống cảnh báo chính.** Grafana dùng để xem biểu đồ.

Lý do ngắn gọn: cảnh báo phải sống được khi thứ khác chết. Luật nằm trong Grafana thì Grafana chết là mất hết cảnh báo, mà không ai biết là đã mất.

## 1. Máy chạy Grafana sập thì sao?

Luật tạo trên giao diện được **lưu trong database của Grafana** và do **chính Grafana kiểm tra**. Khi Grafana sập:

- Không ai kiểm tra luật nữa. Hệ thống có lỗi cũng không có tin nào.
- **Không có thông báo "cảnh báo đã ngừng"**. Im lặng trông giống hệt "mọi thứ ổn". Đây là điều nguy hiểm nhất.
- Mất ổ đĩa mà không sao lưu thì mất luôn các luật.

Đây là **điểm chết duy nhất** (Single Point of Failure). Grafana lại là nơi nhiều người vào, chạy truy vấn nặng, cài plugin, nên dễ hết RAM hơn.

Với Prometheus, luật do Prometheus kiểm tra, Alertmanager gửi tin. Grafana sập chỉ mất màn hình xem.

**Đã thử thật** ([`demo/`](demo)), cả hai bên cùng canh một dịch vụ `shop-api`:

| Tình huống | Alertmanager | Grafana Alerts |
|---|---|---|
| `shop-api` chết, mọi thứ còn sống | Có tin | Có tin |
| `shop-api` chết khi Grafana **và** một Alertmanager đã sập | **Vẫn có tin** | **Không có tin** |

## 2. Lợi thế của Alertmanager khi chạy HA

```text
Prometheus A ─┬─> Alertmanager 1 ─┐
              │        ↕ (báo nhau: tin này gửi rồi)   ──> Slack (1 tin)
Prometheus B ─┴─> Alertmanager 2 ─┘
```

- Prometheus gửi cảnh báo tới **tất cả** Alertmanager. Còn sống một cái là tin vẫn đi.
- Các Alertmanager tự báo nhau tin nào đã gửi, nên **không gửi trùng**. Đã thử: 2 cái cùng nhận, Slack chỉ thấy 1 tin.
- Dựng rất nhẹ: chỉ thêm `--cluster.peer`, **không cần database chung**.
- Khi mạng giữa chúng đứt, chúng chọn thà gửi trùng còn hơn bỏ sót.

Grafana Alerts **cũng chạy HA được**, nhưng nặng hơn: phải chuyển từ SQLite sang PostgreSQL/MySQL dùng chung, và cấu hình các máy Grafana nối với nhau. Database chung đó lại thành một thứ nữa phải lo HA.

Lưu ý với System Architect: chỉ có 2 Alertmanager thì **chưa đủ**. Prometheus chết thì cũng không có cảnh báo. Phải chạy 2 Prometheus cùng cấu hình, và một cảnh báo luôn bật (Watchdog) gửi ra dịch vụ bên ngoài, khi nào im thì bên ngoài báo.

## 3. Giao diện kéo thả và IaC / CI/CD

| Việc | Bấm trên Grafana | File YAML của Prometheus/Alertmanager |
|---|---|---|
| Ai sửa, sửa gì, vì sao | Khó biết lý do | Có trong lịch sử Git |
| Người khác duyệt trước | Không, bấm Save là chạy luôn | Pull Request |
| Kiểm tự động | Không | `promtool check rules`, `promtool test rules`, `amtool check-config` |
| Quay lại bản cũ | Sửa tay | `git revert` |
| Dựng lại ở máy mới | Bấm lại từ đầu, hoặc khôi phục database | Chạy lại là có |
| Giống nhau giữa Dev và Production | Dễ lệch | Dùng chung file |

Trong demo, luật tạo qua Grafana không có trong thư mục dự án, và tạo lại container (không giữ volume) là mất.

Nói cho công bằng: Grafana **có** cách làm bằng file (provisioning YAML, Terraform). Nhưng làm vậy thì cũng phải viết YAML, mất luôn lý do "kéo thả cho sướng tay". File của Grafana lại dài hơn: một luật ở Prometheus khoảng 6 dòng, ở Grafana khoảng 30 dòng.

## 4. So sánh chung

| Tiêu chí | Prometheus + Alertmanager | Grafana Alerts |
|---|---|---|
| Phụ thuộc Grafana | Không | Có |
| HA | Nhẹ, không cần database | Cần database chung |
| Quản lý bằng Git | Tự nhiên | Được, nhưng phải tự ép mình |
| Dễ dùng cho người mới | Phải học YAML, PromQL | **Dễ hơn**, xem trước được trên biểu đồ |
| Nguồn dữ liệu | Chỉ Prometheus | **Nhiều nguồn**: SQL, Loki, CloudWatch... |
| Gom tin, chặn tin thừa | Mạnh (grouping, inhibition, silence) | Có grouping và silence |

## 5. Đề xuất

1. Cảnh báo quan trọng (dịch vụ chết, hết RAM, lỗi 500): **Prometheus + 2 Alertmanager**, file nằm trong Git, sửa qua Pull Request.
2. Grafana nối với Alertmanager để **xem** và tạm tắt cảnh báo trên giao diện. Leader Dev vẫn có chỗ bấm chuột.
3. Grafana Alerts chỉ dùng cho việc phụ: dữ liệu không nằm trong Prometheus (ví dụ số đơn hàng trong SQL), và nạp bằng file.

Khi nào Leader Dev đúng: nhóm nhỏ, một máy, không ai rành YAML. Khi đó Grafana Alerts vẫn tốt hơn nhiều so với không có cảnh báo.

## Kiểm tra

`./test.sh`, kết quả ở [`test-output.txt`](test-output.txt). Prometheus, 2 Alertmanager và Grafana là thật. `shop-api` do `node-exporter` đóng vai, nơi nhận tin là một hộp thư giả.

Một điều gặp khi thử: nếu giết một Alertmanager đúng lúc cụm đang gửi dở tin trước, cái còn lại gửi **2 tin** thay vì 1. Test bây giờ đợi 20 giây cho cụm ổn định rồi mới giết. Việc này khớp với ý ở mục 2: thà trùng còn hơn sót.

Chưa thử: Grafana chạy HA, 2 Prometheus, và Slack thật. Phần so sánh các mục đó là phân tích.
