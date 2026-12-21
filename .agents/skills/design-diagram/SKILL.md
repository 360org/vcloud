---
name: design-diagram
description: "Thiết kế và xuất sơ đồ hệ thống (Activity, Sequence, Architecture Flowchart, State, ERD) theo chuẩn docs/diagrams/ của repo VCloud/VMobile. Hỗ trợ xuất HTML Mermaid tương tác (chữ to rõ, zoom/pan), ảnh PNG nét cao qua Puppeteer, và tài liệu Markdown/Draw.io đi kèm. Kích hoạt khi người dùng yêu cầu vẽ, thiết kế, cập nhật hoặc render sơ đồ, flowchart, sequence diagram, activity diagram."
---

# Design Diagram Skill (VCloud & VMobile)

Skill chuẩn hóa quy trình thiết kế, lưu trữ và xuất sơ đồ hệ thống trong thư mục `docs/diagrams/` của repository.

## 1. Cấu trúc lưu trữ chuẩn

Mỗi phân hệ nằm trong một thư mục riêng dưới `docs/diagrams/<module>/`:

```text
docs/diagrams/
├── README.md                          # Mục lục tổng hợp tất cả sơ đồ
├── scripts/
│   └── render.js                      # Script Puppeteer render HTML → PNG
└── <module>/
    ├── <name>.html                    # Nguồn Mermaid HTML (mở xem trực tiếp / render)
    ├── <name>.png                     # Ảnh PNG nét cao (render từ HTML)
    ├── <name>.svg                     # Vector (nếu có)
    ├── <name>.drawio                  # Nguồn Draw.io XML (nếu có)
    └── <name>.md                      # Đặc tả luồng đi kèm (khi cần)
```

## 2. Quy trình thực hiện

1. **Xác minh thực tế từ code trước khi vẽ (Anti-Guessing)**
   - Đọc controller, model, service hoặc spec liên quan để lấy đúng tên model/endpoint/bước xử lý.
   - Không bịa node, luồng hoặc tên API chưa có trong code.

2. **Chọn loại sơ đồ phù hợp**
   - `flowchart TD` / `flowchart LR`: luồng xử lý, Activity Diagram (dùng `START(( )):::startNode`, `END(((o))):::endNode`, thanh `FORK`/`JOIN` như mẫu repo).
   - `sequenceDiagram`: tương tác API đa tầng (Mobile App ↔ Backend Odoo ↔ Master Hub / FCM / Webhook).
   - `stateDiagram-v2`: vòng đời trạng thái record/ticket/session.
   - `erDiagram`: cấu trúc bảng / quan hệ dữ liệu.

3. **Tạo file HTML Mermaid từ template**
   - Sao chép [templates/mermaid-activity.html](./templates/mermaid-activity.html) vào `docs/diagrams/<module>/<name>.html`.
   - Giữ container `#container` rộng `1000px` (hoặc tăng lên `1200px`–`1400px` cho Sequence Diagram ngang nhiều actor).
   - Giữ font chữ lớn (`nodeLabel` ~`24px–26px`, `edgeLabel` ~`20px–22px`) để khi xem preview thu nhỏ vẫn đọc rõ.
   - Nếu nhãn node có ký tự đặc biệt (`(`, `)`, `[`, `]`, `:`, `/`), **luôn bọc trong dấu ngoặc kép `"..."`**.

4. **Render PNG nét cao**
   - Chạy script tham số hóa đi kèm skill:
     ```powershell
     node .agents/skills/design-diagram/scripts/render.js docs/diagrams/<module>/<name>.html docs/diagrams/<module>/<name>.png
     ```
   - Yêu cầu môi trường: `puppeteer` đã được cài đặt trong Node (`node_modules` cục bộ hoặc global). Nếu thiếu, báo rõ cho anh Tân thay vì tự ý cài package vào `package.json` của repo.

5. **Kiểm tra & cập nhật mục lục**
   - Kiểm tra file PNG tạo ra (kích thước > 0, không bị cắt mất node/label).
   - Nếu là sơ đồ mới, bổ sung một mục vào `docs/diagrams/README.md`.
   - Luôn báo cáo **đường dẫn tuyệt đối đầy đủ** cho các file đã tạo/cập nhật.

## 3. Lưu ý cú pháp Mermaid an toàn

- Xuống dòng trong nhãn node dùng `<br/>`.
- Dùng `classDef` rõ ràng, tương phản cao trên nền trắng (`#ffffff`) để in/chụp slide đều nét.
- Tránh HTML tag phức tạp ngoài `<br/>` trong nhãn Mermaid.
- Không lồng quá nhiều subgraph sâu gây vỡ layout khi render PNG.
