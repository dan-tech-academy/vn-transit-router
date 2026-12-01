# Định dạng dữ liệu tuyến (lược đồ 1)

Mọi nguồn dữ liệu (OpenStreetMap, lịch chạy bổ sung, GTFS của đơn vị vận hành) đều phải ra đúng định dạng này trước khi phát hành. `tool/normalize.py` đưa dữ liệu về dạng chuẩn và kiểm tra; `tool/publish_data.py` từ chối phát hành file không đạt.

## File gốc `data/transit.json.gz`

JSON nén gzip, UTF-8, chuỗi ở dạng NFC, không có khoảng trắng thừa hay ký tự ẩn.

| Trường | Kiểu | Quy định |
|---|---|---|
| `schema` | số nguyên | `1`. Tăng khi thay đổi làm bản app đã phát hành không đọc được |
| `generated` | chuỗi | ngày tạo dữ liệu, `YYYY-MM-DD` |
| `source` | chuỗi | ghi công các nguồn, cách nhau bằng `; ` |
| `stops` | mảng | mỗi trạm là `[vĩ độ, kinh độ, tên]`; toạ độ WGS84 làm tròn 6 chữ số, nằm trong Việt Nam; tên có thể rỗng. Vị trí trong mảng là mã trạm: chỉ thêm vào cuối, không đổi thứ tự |
| `routes` | mảng | mỗi phần tử là **một chiều** của một tuyến, xem bảng dưới |

### Một chiều tuyến

| Trường | Kiểu | Quy định | GTFS tương ứng |
|---|---|---|---|
| `city` | chuỗi, bắt buộc | tỉnh/thành để nhóm tuyến, ví dụ `TP. Hồ Chí Minh` | tham số `--city` |
| `id` | số nguyên, duy nhất | mã quan hệ OpenStreetMap; tuyến nhập từ GTFS dùng số từ 10¹² trở lên, ổn định theo nguồn, tuyến và chiều | `route_id` + `direction_id` |
| `ref` | chuỗi | số hiệu tuyến, ví dụ `61-3` | `route_short_name` |
| `name` | chuỗi, bắt buộc | tên tuyến | `route_long_name` |
| `from`, `to` | chuỗi | tên điểm đầu, điểm cuối | trạm đầu, trạm cuối |
| `mode` | chuỗi | `bus`, `metro` hoặc `ferry` | `route_type` |
| `net` | chuỗi | mạng lưới, ví dụ `Hanoibus` | tham số `--network` |
| `op` | chuỗi | đơn vị vận hành, tên đầy đủ không viết tắt; nhiều đơn vị cách nhau bằng `;` | `agency_name` |
| `col` | chuỗi | rỗng hoặc `#rrggbb` chữ thường | `route_color` |
| `hw` | số nguyên hoặc `null` | giãn cách chuyến, 1–720 phút | `frequencies.txt` hoặc trung vị khoảng cách các chuyến |
| `oh` | chuỗi | giờ chạy tại trạm đầu, xem dưới | `calendar.txt`, `stop_times.txt` |
| `charge` | chuỗi | rỗng, `7000 VND` hoặc `15000-22000 VND` | `fare_attributes.txt` |
| `src` | chuỗi, bắt buộc | nguồn của bản ghi: `osm` hoặc `gtfs:<tên nguồn>` | tham số `--feed` |
| `sched`, `schedf` | chuỗi, tuỳ chọn | nguồn bổ sung giờ chạy/giãn cách và các trường nó điền | |
| `stops` | mảng số nguyên | vị trí các trạm trong `stops`, theo thứ tự đi; ít nhất 2 | `stop_times.txt` |
| `dist` | mảng số nguyên | mét dọc tuyến tới từng trạm; bắt đầu từ 0, không giảm | |
| `idx` | mảng số nguyên | vị trí của từng trạm trong `shape`; không giảm | |
| `shape` | chuỗi | đường đi, mã hoá polyline của Google (độ chính xác 5) | `shapes.txt` |

`stops`, `dist` và `idx` cùng độ dài.

### Giờ chạy (`oh`)

Tập con của cú pháp `opening_hours` của OpenStreetMap. Các quy tắc cách nhau bằng `; `, mỗi quy tắc là `[ngày ]giờ`:

- Ngày: `Mo Tu We Th Fr Sa Su`, khoảng `Mo-Fr`, danh sách `Sa,Su`. Bỏ trống nghĩa là mọi ngày.
- Giờ: khoảng `05:00-21:00` (chạy liên tục theo `hw`) hoặc giờ xuất bến lẻ `07:00,17:15`. Giờ sau nửa đêm của cùng ngày dịch vụ ghi quá 24 giờ, tới `29:59`: khoảng `05:00-25:00`, giờ lẻ `24:30`.
- Ngày vừa có khoảng vừa có giờ lẻ: trong khoảng thì app tính thời gian chờ theo `hw`, ngoài khoảng thì chờ đúng giờ lẻ.

Ví dụ: `Mo-Fr 05:00-21:00; Sa 07:00,17:15`.

## File phát hành

`python3 tool/publish_data.py` tách file gốc thành mỗi tỉnh/thành một file `v/<phiên bản>/<tỉnh-thành>.json.gz` có `schema`, `city`, `stops`, `routes`. Trạm có thêm giá trị thứ tư là vị trí của nó trong file gốc. `manifest.json` ghi `format`, `schema`, `version`, `generated`, `source` và danh sách `files`, mỗi tỉnh/thành một mục:

| Trường | Quy định |
|---|---|
| `id` | mã tỉnh/thành, chữ thường không dấu nối bằng `-` (`tp-ho-chi-minh`, `ha-noi`); app dùng mã này để chọn file cần tải, không đổi sau khi phát hành |
| `city` | tên hiển thị, trùng `city` của các tuyến trong file |
| `bbox` | `[nam, tây, bắc, đông]` bao mọi trạm trong file |
| `path` | đường dẫn file so với `manifest.json` |
| `bytes`, `sha256` | kích thước và mã kiểm tra của file nén |
| `routes`, `stops` | số chiều tuyến và số trạm |

App chỉ tải file của tỉnh/thành đang chọn (hiện mở TP. Hồ Chí Minh và Hà Nội).

App bỏ qua trường nó không biết, nên thêm trường mới không cần đổi `schema`.

## Nhập dữ liệu chính thức (GTFS)

```bash
python3 tool/import_gtfs.py feed.zip --city "TP. Hồ Chí Minh" --feed hcmc-bus \
    --network "Xe buýt Thành phố Hồ Chí Minh" --replace --date 2027-01-31
python3 tool/publish_data.py --upload
```

- Mỗi chiều của mỗi tuyến thành một bản ghi, theo dãy trạm mà nhiều chuyến đi nhất; các biến thể lộ trình khác bị bỏ.
- Lịch chỉ ghi theo thứ trong tuần: dịch vụ chỉ khai bằng ngày cụ thể (`calendar_dates.txt`) được coi là chạy hằng tuần vào các thứ đó, không xét ngày hiệu lực của `calendar.txt` và các ngày thêm/bỏ riêng lẻ (lễ, Tết) của dịch vụ đã có lịch tuần.
- Nhập lại cùng `--feed` thì thay các tuyến đã nhập trước đó.
- `--replace` xoá tuyến cùng loại phương tiện và cùng số hiệu trong tỉnh/thành đó từ nguồn khác, để dữ liệu chính thức thay OpenStreetMap theo từng tuyến.
- Không dùng thời gian chạy giữa các trạm của GTFS: app vẫn tính theo tốc độ trung bình.
- Kết quả đi qua `normalize.py`; không đạt thì không ghi gì.

Nguồn không phải GTFS: viết script tạo bản ghi theo bảng trên rồi chạy `python3 tool/normalize.py`.
