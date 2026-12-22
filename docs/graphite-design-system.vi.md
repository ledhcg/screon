# SCREON — GRAPHITE DESIGN SYSTEM

**Phiên bản:** 1.0 · Design proposal  
**Phạm vi:** iPhone, iPad và macOS  
**Ngôn ngữ UI:** English  
**Mục đích:** Đặc tả giao diện để thiết kế và triển khai, dựa trên concept Graphite Monochrome của Screon.

> Screon là ứng dụng điều khiển Mac từ xa. Design system này định nghĩa diện mạo mới, không tự ý thay đổi giao thức kết nối, cơ chế xác thực, thuật toán quả cầu ghép đôi hay tính năng sản phẩm. Đây là đặc tả đề xuất, chưa xác nhận đã được triển khai hay đo kiểm trên codebase thực tế.

---

## 1. Design direction

### 1.1. Graphite Monochrome

Một hệ thống giao diện trung tính, chính xác, ít nhiễu, tạo cảm giác công cụ chuyên nghiệp. Screon nên hiện đại nhờ cách tổ chức thông tin, khoảng trắng, typography và interaction, không dựa vào một màu thương hiệu bão hòa.

**Đặc trưng thị giác**

- **Neutral:** Xám graphite, đen, trắng, xám bạc. Không ám lục hay xanh lam trong nền, đường viền và bề mặt.
- **Precision:** Căn chỉnh theo lưới, nét icon đồng đều, các thành phần cùng chức năng có cùng chiều cao và trạng thái.
- **Clarity:** Một hành động chính rõ ràng trên mỗi bước, thông tin ưu tiên theo ngữ cảnh.
- **Calm:** Ít đường viền, đổ bóng tiết chế, motion ngắn và có chủ đích.
- **Distinctive:** Pairing Orb là điểm nhấn riêng: hạt trắng, vàng kim, đồng; ứng dụng không cần màu nhấn nổi bật ở mọi màn hình.
- **Native feel:** Tôn trọng thói quen tương tác và kích thước khác nhau của iOS, iPadOS, macOS, nhưng không sao chép nguyên giao diện một ứng dụng khác.

### 1.2. Vấn đề của giao diện cũ cần xử lý

| Vấn đề | Quyết định thiết kế mới |
|---|---|
| Xanh ngọc xuất hiện trên nền tối, nút, icon, toggle, focus ring | Thay bằng neutral ở tất cả vai trò không mang ý nghĩa trạng thái |
| Nhiều outline đồng thời trên card, nút, field | Sử dụng phân cấp màu bề mặt và khoảng cách; chỉ dùng border khi cần phân ranh tương tác |
| Nút Screen và App Mode có trọng lượng thị giác nặng | Dùng secondary filled button, ưu tiên một primary action khi luồng cần quyết định |
| Các màn hình có độ bo và mật độ thông tin không đồng nhất | Dùng token hình học và spacing thống nhất, nhưng thích ứng từng nền tảng |
| Màu thương hiệu cạnh tranh với Pairing Orb | Để Orb là điểm nhấn; giữ vùng xung quanh đen trung tính |
| Trạng thái lỗi và hạn chế khó phân biệt | Phân tách rõ capability, connection và warning; luôn có nhãn bằng chữ |

### 1.3. Các điều không được làm

- Không dùng teal, turquoise, cyan, aqua, mint, màu xanh ngọc hoặc neutral ám xanh ngọc làm accent.
- Không đổi toàn bộ màn hình thành pure black trên Dark Mode; vẫn cần phân lớp nền và surface. Ngoại lệ là chế độ remote viewer và khu vực camera/Orb khi cần.
- Không dùng glass blur nặng, gradient thương hiệu, glow trên nút bấm, shadow nhiều lớp, hoặc thiết kế neon.
- Không tô màu cả card, sidebar, title, icon chỉ để trang trí.
- Không thêm tính năng giả, badge giả, trạng thái kết nối không có dữ liệu, hoặc rút gọn cảnh báo an ninh làm mất nghĩa.
- Không làm việc nhận diện thiết bị hoặc xác thực khó tiếp cận chỉ vì mục tiêu thẩm mỹ.

---

## 2. Color system

### 2.1. Semantic color tokens

Mỗi màn hình dùng token theo vai trò, **không hard-code màu theo component**. Màu dưới đây là sRGB HEX đề xuất; cần kiểm tra lại độ tương phản trên bản render thật, đặc biệt khi sử dụng opacity hoặc vật liệu hệ thống.

| Token | Light | Dark | Mục đích |
|---|---|---|---|
| `canvas` | `#F5F5F5` | `#101012` | Nền cửa sổ / màn hình |
| `surface` | `#FFFFFF` | `#1C1C1F` | Card, panel, group |
| `surfaceRaised` | `#FFFFFF` | `#252529` | Sheet, popover, overlay |
| `surfaceSubtle` | `#F0F0F1` | `#161618` | Nền phụ, vùng được nhóm |
| `surfaceInteractive` | `#EDEDEF` | `#2B2B30` | Nút phụ, icon tile |
| `surfaceHover` | `#E5E5E7` | `#343438` | Hover macOS |
| `surfacePressed` | `#DADADC` | `#3C3C41` | Pressed |
| `surfaceSelected` | `#E8E8EA` | `#323237` | Sidebar row, segmented item nền phụ |
| `textPrimary` | `#18181B` | `#F4F4F5` | Nội dung chính |
| `textSecondary` | `#52525B` | `#B4B4BC` | Nhãn phụ, metadata quan trọng |
| `textTertiary` | `#71717A` | `#A1A1AA` | Metadata, placeholder có nhãn riêng |
| `textDisabled` | `#A1A1AA` | `#6F6F77` | Component thực sự bị disable |
| `separator` | `#E4E4E7` | `#2D2D32` | Separator nội bộ |
| `borderSubtle` | `#E0E0E3` | `#303035` | Ranh giới nhẹ giữa surface và canvas |
| `borderStrong` | `#888890` | `#777780` | Trường nhập khi cần nhận diện rõ hoặc đường viền focus hỗ trợ |
| `actionPrimary` | `#18181B` | `#F4F4F5` | Primary CTA |
| `actionPrimaryText` | `#FFFFFF` | `#18181B` | Chữ/icon trên primary CTA |
| `actionPrimaryHover` | `#303035` | `#E4E4E7` | Primary hover |
| `actionPrimaryPressed` | `#3F3F46` | `#D4D4D8` | Primary pressed |
| `actionDisabled` | `#E7E7E9` | `#2D2D32` | Nền CTA không khả dụng |
| `focusRing` | `#52525B` | `#D4D4D8` | Focus bàn phím có thể nhận thấy rõ |
| `scrim` | `#000000` @ 24% | `#000000` @ 52% | Modal scrim, không nhuộm màu nền |
| `viewerCanvas` | `#000000` | `#000000` | Remote screen viewer |
| `pairingCanvas` | `#080809` | `#080809` | Camera / nền Orb |

### 2.2. Status colors

Màu ngữ nghĩa chỉ xuất hiện tại dấu chấm, icon, thông báo và hành động có ý nghĩa tương ứng. Không dùng chúng cho trạng thái selected hoặc active thông thường.

| Trạng thái | Indicator (light/dark) | Text light | Text dark | Background light/dark (nếu thật sự cần) |
|---|---|---|---|---|
| Connected / Available | `#34C759` | `#166534` | `#86EFAC` | `#F0FDF4` / `#17271B` |
| Warning / Limited | `#F5A524` | `#92400E` | `#FCD34D` | `#FFFAEB` / `#2A2114` |
| Error / Destructive | `#EF4444` | `#B91C1C` | `#FCA5A5` | `#FEF2F2` / `#301A1C` |
| Offline / Not seen | `#888891` | `#52525B` | `#B4B4BC` | neutral surface |
| Pending / Connecting | neutral, dùng progress | `#52525B` | `#B4B4BC` | neutral surface |

**Quy tắc:** Chấm xanh lá Connected không phải màu thương hiệu. Mọi điểm chấm phải kèm nhãn để người dùng không phụ thuộc vào màu. Không dùng chấm xanh để biểu thị "Ready, with limits"; trạng thái này cần cảnh báo amber. Nút bật/tắt đang On sử dụng primary neutral, không sử dụng cyan hay xanh lá mặc định làm màu thương hiệu.

### 2.3. Pairing Orb palette

Bảng màu gợi ý cho phần nghệ thuật của Orb: `#F8F7F2` (spark highlights), `#F6CF87` (soft gold), `#D49A50` (warm gold), `#A55D43` (copper). Các mã này là **tham chiếu visual sRGB**, không phải trực tiếp là tham số linear-light cho renderer hay đảm bảo giải mã quang học.

- Nền: `pairingCanvas`; texture hạt vẫn có vùng tối rõ, không lấp đầy bằng gradient.
- Không làm Orb phẳng thành một hình tròn đặc hay đổi sang biểu tượng QR.
- Giữ nguyên hình học/particle count, kích thước, motion, độ sáng, thông tin nhúng của cơ chế hiện hữu nếu đang sửa riêng theme giao diện.
- Nếu muốn đổi palette thật của renderer: chuyển đổi màu theo đúng color space, làm benchmark camera trên từng thiết bị và xác nhận không ảnh hưởng nhận diện/giải mã trước khi phát hành.
- Khi ở camera scan, UI khung hướng dẫn là overlay; không thêm marker vào dữ liệu quang học hoặc thay đổi optical encoding chỉ vì trang trí.

### 2.4. Contrast và độ đọc

Mục tiêu thiết kế: nội dung thông thường đạt độ tương phản ít nhất 4.5:1; chữ lớn và biên nhận diện UI quan trọng ít nhất 3:1 với nền cạnh nó. Không dùng `textDisabled` cho thông tin mà người dùng cần đọc. Các màu status indicator sáng có thể không đạt mức tương phản cho chữ, vì vậy luôn dùng token status text riêng. Đo lại contrast cho các tổ hợp active, hover, selected, pressed, error, focus và trong thực tế hiển thị trên các thiết bị.

---

## 3. Typography

Sử dụng font hệ thống SF Pro theo môi trường Apple. Không yêu cầu tải font ngoài. Dùng SF Mono hoặc monospaced system design cho mã ghép đôi, địa chỉ, port, khi alignment có ý nghĩa.

| Token | iOS/iPadOS (pt mặc định) | macOS (pt mặc định) | Weight | Ứng dụng |
|---|---:|---:|---|---|
| `display` | 30–34 | 26–30 | Semibold/Bold | Tiêu đề chính khi cần, không phải mọi dialog |
| `pageTitle` | 26–30 | 22–24 | Semibold | Screon / Overview / Devices |
| `sectionTitle` | 15–17 | 13–15 | Semibold | This Mac, Network, Appearance |
| `cardTitle` | 17 | 14–15 | Semibold | Tên Mac / iPad / iPhone |
| `body` | 15–16 | 13 | Regular | Nội dung, list |
| `button` | 15–16 | 13 | Medium/Semibold | CTA |
| `caption` | 12–13 | 11–12 | Regular/Medium | IP, timestamp, status metadata |
| `pairCode` | 40–48 | 42–54 | Semibold, monospaced digits | 123 456 |
| `technical` | 13–14 | 12–13 | Regular, monospaced | Hostname / port / address khi cần |

- Sử dụng hierarchy bằng size, weight, khoảng cách; không dùng nhiều loại màu chữ.
- Tên thiết bị tối đa 2 dòng khi cần; địa chỉ dài có thể truncate middle hoặc wrap phù hợp; hỗ trợ chọn/copy ở màn chi tiết kỹ thuật.
- Tách số ghép đôi thành hai cụm bằng space; không ngắt dòng mã.
- Dynamic Type trên iOS/iPadOS: ưu tiên system text styles và scaling. Ở cỡ lớn, hành động card chuyển từ ngang sang dọc, sheet có scroll, không ép cắt text.
- Không sử dụng uppercase cho nội dung dài hoặc chữ tracking rộng như trang quảng cáo.
- Các giá trị pt là baseline thiết kế, phải thích ứng theo cửa sổ và Accessibility Text Size.

---

## 4. Geometry, spacing và layout

### 4.1. Spacing scale

`space.0 = 0`, `space.1 = 4`, `space.2 = 8`, `space.3 = 12`, `space.4 = 16`, `space.5 = 20`, `space.6 = 24`, `space.8 = 32`, `space.10 = 40`, `space.12 = 48` pt.

| Element | Giá trị đề xuất |
|---|---:|
| Page inset iPhone | 16–20 pt |
| Page inset iPad/macOS | 24 pt (cửa sổ compact: 16 pt) |
| Card padding | 14–16 pt iOS/iPadOS, 12–16 pt macOS |
| Gap giữa device cards | 12 pt |
| Gap giữa icon và text | 10–12 pt |
| Gap giữa title và metadata | 4 pt |
| Gap giữa hai hành động | 8 pt |
| Khoảng giữa section | 24 pt |
| Dialog padding | 20–24 pt iOS, 24–28 pt macOS |
| Sidebar row inset | 8–12 pt |

### 4.2. Corner radius

| Token | Radius | Sử dụng |
|---|---:|---|
| `radius.sm` | 8 | macOS button, compact row, input |
| `radius.md` | 10–12 | iOS button, icon tile, compact panel |
| `radius.lg` | 16 | Device card, content panel |
| `radius.xl` | 20 | Popover / floating controls lớn |
| `radius.sheet` | native; khoảng 24–28 nếu custom | iOS sheet |
| `radius.pill` | 999 | Trạng thái compact / control dạng capsule khi có lý do |

Trên macOS có thể dùng radius nhỏ hơn để tránh cảm giác giao diện mobile phóng to. Sử dụng rounded continuous shape khi thích hợp; tránh mỗi góc một loại radius.

### 4.3. Borders, shadow và materials

- Separator 1 physical pixel hoặc hairline theo display scale; tránh cộng nhiều lớp border.
- Card: sử dụng `surface` và `borderSubtle` khi nền gần giống; không bắt buộc outline khi grouping đã đủ rõ.
- Có thể dùng shadow nhẹ trên popover, sheet và floating controller: black alpha 8–12%, blur 12–20, y 4–6 (Light); Dark dùng shadow black alpha 20–30%, tiết chế.
- Không đổ bóng từng button/card ở list chính. Không dùng chỉ opacity để mô tả trạng thái.
- Surface/overlay remote viewer có thể dùng hệ thống blur/translucency nhẹ nếu đảm bảo contrast và Reduce Transparency; khi transparency giảm, thay bằng solid graphite.

---

## 5. Iconography

Screon dùng một family icon gốc, tham chiếu định hướng đã định cho app: grid 24×24, centerline, stroke 1.75, round caps/joins, live area 2.5–21.5, khoảng hở tối thiểu ưu tiên 2.2 đơn vị, radius khoảng 3–4 với icon dạng box. Signature detail: một khoảng ngắt nhỏ khoảng 2.5 đơn vị tại nơi outline có vị trí hợp lý; không ép chi tiết này nếu làm mất nghĩa. Không copy icon set bên ngoài.

| Token | Kích thước render | Mục đích |
|---|---:|---|
| `iconSmall` | 16 pt | Metadata, warning/status nhỏ |
| `iconDefault` | 18–20 pt | Button, sidebar, menu |
| `iconLarge` | 24 pt | Device icon, setting chính |
| `iconHero` | 28–32 pt | Pair/permission/destructive dialog |

- Icon cùng label render cùng `foregroundStyle` semantic với text; không tạo icon màu brand riêng.
- Device icon tối giản theo loại máy nếu có dữ liệu thật: Mac desktop/laptop, iPhone, iPad. Không đoán model.
- Icon trong tile: nền `surfaceInteractive`; tile 40–44 pt trên iOS; 32–36 pt trên macOS; không thêm border.
- Icon stroke phải rõ ở 18 pt; tránh detail quá nhỏ và fill lớn mất cân bằng.
- Icon-only control cần accessibility label, tooltip trên desktop và vùng bấm đủ lớn; kích thước glyph không bằng kích thước hit target.

---

## 6. Component system

### 6.1. Buttons

| Variant | Background | Foreground | Border | Khi dùng |
|---|---|---|---|---|
| Primary | `actionPrimary` | `actionPrimaryText` | none | Pair, Continue, Connect, They match, Done (một CTA ưu tiên khi có thứ bậc) |
| Secondary | `surfaceInteractive` | `textPrimary` | none mặc định | Screen, App Mode, Cancel, Pair another |
| Tertiary / Ghost | transparent | `textPrimary` | none | Menu action, Edit, More, Undo |
| Outline | transparent hoặc `surface` | `textPrimary` | `borderStrong` khi cần | Lựa chọn song song cần phân biệt ranh giới |
| Destructive | `#B91C1C` (light), `#EF4444` (dark) | trắng ở light, charcoal ở dark nếu đạt contrast | none | Delete/Remove sau xác nhận |
| Disabled | `actionDisabled` | `textDisabled` | none | Hành động không khả dụng |

- iPhone/iPad: chiều cao đề xuất 46–48 pt cho button chính; secondary 44 pt; hit target tối thiểu 44×44 pt. Icon 18–20 pt, gap icon/text 7–8 pt.
- macOS: primary/secondary 30–34 pt tùy density; toolbar compact có kích thước phù hợp desktop; không ép giao diện desktop thành các nút cao 48 pt. Giữ đủ vùng tương tác, focus dễ thấy.
- Padding ngang 14–16 pt iOS; 12–14 pt macOS. Radius 10–12 pt iOS; 8–10 pt macOS.
- Hover: token Hover, không glow. Pressed: token Pressed, optional scale 0.98 trong 100 ms trên touch (không cần trên desktop). Loading: giữ chiều rộng, thay/đi kèm progress và nhãn; vô hiệu hóa submit lặp nếu thao tác đang chạy.
- Secondary equal actions trong cùng card có cùng kích thước. Không tô primary cả hai nếu không có hành động nổi bật hơn theo ngữ cảnh.
- Destructive không dựa chỉ vào đỏ; label rõ ràng, xác nhận khi cần. Kiểm tra contrast thực tế của button destructive ở cả hai theme.

### 6.2. Icon button

- Circle hoặc rounded square khi hợp lý, không bao viền mỗi icon.
- iPhone: 44×44 hit area, glyph 18–22 pt; icon Settings là neutral filled; Add là primary filled (dấu + tương phản).
- macOS: dùng compact icon button, hover rõ, tooltip đầy đủ.
- Close/X và More không dùng cùng treatment với destructive action; chỉ nút ngắt phiên hoặc hành động nguy hiểm có màu semantic thích hợp.

### 6.3. Device card / connection card

**Cấu trúc**

```text
┌──────────────────────────────────────┐
│ [device]  Mac mini              ···  │
│           ● Connected                │
│           alice@192.168.1.10:5900     │
│                                      │
│ [  Screen  ]      [  App Mode  ]      │
└──────────────────────────────────────┘
```

- Device name: `cardTitle`; status: `caption` với semantic dot/text; hostname/account/IP: `caption`, neutral.
- Tile thiết bị 42×42, gap 12; More nằm ngang hàng title hoặc căn giữa header block, có hit target riêng.
- Card radius 16, padding 14–16, khoảng actions 12–16 từ metadata, gap button 8.
- Screen và App Mode ở hai cột cân nhau khi đủ chỗ. Nếu cỡ chữ lớn/chiều rộng hẹp, stack vertical. Không ẩn action thiết yếu chỉ vì width.
- Nếu App Mode chưa cấu hình, hiển thị `Set up App Mode` thay cho nhãn đã sẵn sàng. Button có thể full-width theo số action khả dụng và độ dài nhãn.
- Card không tạo cảm giác là một button nếu bên trong có nhiều hành động độc lập; chỉ làm cả card tappable nếu có hành vi riêng được định nghĩa.
- Khi no device: empty state với icon máy + “No computers yet” + action “Add a computer”; không cần illustration lớn hay filler.

### 6.4. Status indicator

| State | Dấu hiệu | Copy mẫu |
|---|---|---|
| Connected | 7–8 pt green dot + chữ | Connected / Controlling |
| Available | green dot + chữ | Available |
| Offline | neutral gray dot | Offline / Not seen (theo dữ liệu) |
| Connecting | progress neutral + chữ | Connecting… |
| Limited | amber icon/dot + chữ | Ready, with limits |
| Error | red alert icon + mô tả | Connection failed |
| Unknown | gray dot/không dot + chữ | Unknown status, nếu thực sự có trạng thái này |

Không xem Available và Connected là một trạng thái. Không dùng green status nếu khả năng kết nối chưa được xác nhận. Không tự suy diễn online từ thiết bị đã lưu.

### 6.5. List rows, sidebar và menu

- Settings list: icon trái nếu cần, label, value hoặc accessory phải, divider neutral có inset. Group rows chung một surface; không vẽ một card cho từng dòng.
- Desktop sidebar: rộng khoảng 180–220 pt; row height 30–36; icon 16–18, text 13–14. Selected background `surfaceSelected`, label `textPrimary` semibold, radius 8–10. Không dùng accent teal hoặc thanh highlight màu.
- Badge/count chỉ dùng khi có số từ dữ liệu thật (Devices, Permissions); badge permissions cảnh báo có thể amber nếu có yêu cầu thực tế.
- Context menu: Rename/Edit, Change password, Streaming, Pair again, Delete theo capability. Dùng separator trước Delete; nêu rõ destructive bằng icon + red text.
- Không thêm icon cho mọi hàng nếu label và trailing value đã rõ; duy trì icon family đồng nhất nơi dùng.

### 6.6. Text field

- Label ngoài field, ví dụ “Mac account”, “Password”, “Address”. Placeholder không thay cho label.
- Nền `surfaceSubtle` hoặc `surface`; border 1 px/pt phù hợp với contrast, focus neutral, error border đỏ.
- Height 44–48 pt trên iOS, 30–34 pt macOS. Padding ngang 12, radius 10–12/8–10.
- Password có show/hide nếu flow hiện tại hỗ trợ; không hiển thị secret trong log, alert hoặc screenshot. Address và port dùng technical typography tùy ngữ cảnh.
- Invalid: icon + message bên dưới, liên kết lỗi với field/accessibility, không chỉ đổi màu. Trạng thái disabled khác read-only.
- Có thể dùng spinner khi xác minh, không reset input khi lỗi. Giữ logic validation hiện hữu.

### 6.7. Toggle, segmented control

- Toggle On: neutral primary track, knob tương phản; Off: track neutral, knob nhận diện rõ; không dùng teal. Giữ affordance và accessibility; có thể dùng native control với tint semantic thích hợp nếu khả thi.
- Segmented System / Light / Dark: track `surfaceInteractive`, selected item `surface` ở light hoặc `actionPrimary` ở dark nếu dùng kiểu high-contrast; selected label có foreground tương ứng. Hỗ trợ radio/selection semantics, không chỉ đổi màu.
- Không thay đổi logic System (theo appearance môi trường) khi lựa chọn theme.

### 6.8. Sheet, popover, alert

| Thành phần | Cấu trúc |
|---|---|
| Sheet iOS | Native sheet hoặc custom tương đương; handle nếu có thể kéo; title + close; nội dung có scroll; action ở dưới; background neutral |
| Popover macOS | Nền raised; spacing 12–16; max width tham khảo 320–380 pt; menu rows rõ ràng; shadow nhẹ |
| Confirmation | Hero icon neutral hoặc semantic, title, giải thích ngắn, action an toàn + action xác nhận |
| Error inline | Icon warning/error + mô tả nguyên nhân và action khắc phục khi thực sự có |
| Banner | Tối đa 1–2 dòng chính, action phù hợp; không tự biến mất nếu người dùng cần xử lý |

Không đặt action quyết định trong một vùng bị keyboard che. Modal focus/traversal phải hợp lý; với cảnh báo quan trọng, không auto-dismiss chỉ để giao diện gọn hơn.

---

## 7. Screen specification — iOS / iPadOS

### 7.1. Computers (Home)

- Safe area header: “Screon” căn trái, title 28–30 semibold; Settings và Add căn phải, gap 8–12, padding ngang 16–20.
- Danh sách device cards cuộn dọc, spacing 12. Ưu tiên status rồi technical metadata.
- Không thêm tab bar, search hoặc nhóm tab nếu tính năng hiện tại không cần. Khi list dài, cân nhắc search theo nhu cầu thực tế, không phải yêu cầu mặc định.
- iPad: card có max width phù hợp (khoảng 440–520 pt/cột); dùng 2 cột khi width và font scaling cho phép (mốc tham khảo 900 pt), hoặc split layout khi có detail thật. Không stretch card/button hết chiều ngang màn hình lớn vô ích. Khi hẹp, dùng 1 cột.

### 7.2. Add a computer

- Sheet title “Add a computer” + Close.
- Hành động scan: “Scan an orb” với icon gốc; primary neutral, full-width.
- Address dưới label; input/validation giữ nguyên. Continue có thể là primary ở bước nhập hợp lệ hoặc secondary trước khi xác thực. Không có hai CTA cùng ưu tiên nếu không cần.
- “Send computers to another device” là row phụ có chevron, chỉ khi feature tồn tại.
- Keyboard: input trong scroll view; CTA tiếp cận được khi mở bàn phím.

### 7.3. Login / password / connection error

- Title là machine name hoặc address; label Mac account/Password; show/hide password và Remember password giữ chức năng.
- Inline connection error rõ vị trí; có action hoặc hướng dẫn xử lý nếu ứng dụng có thông tin thật. Không rút gọn mã lỗi cần thiết cho support.
- Cảnh báo mạng/transport giữ nguyên ý nghĩa và chỉ hiển thị dựa vào mode thực tế. Không thay đổi tuyên bố encryption hoặc security chỉ vì rebrand.
- CTA “Connect” neutral; disabled khi không có dữ liệu bắt buộc; loading khi đang kết nối.
- Dark mode cùng cấu trúc với Light; không giảm contrast của lỗi.

### 7.4. Settings

- Group theo Appearance, Network, Tailscale nếu tồn tại. Rõ giá trị System/Light/Dark, trạng thái Wi-Fi, kết nối Tailscale, địa chỉ.
- Sensitive token nằm trong field bảo mật, masked nếu hỗ trợ. Chú thích Keychain/chia sẻ dữ liệu hiển thị đúng như app thực sự vận hành; không tự thêm bảo đảm.
- CTA “Save” dựa vào dirty/valid state hiện tại, không dùng màu teal. Version nhỏ và neutral ở cuối nếu cần.
- Settings có scroll, phân tách group bằng whitespace, không từng row outline.

### 7.5. Delete device confirmation

- Centered destructive icon `trash` trong tile neutral hoặc red subtle.
- “Delete ‘Mac mini’?” + mô tả hậu quả chính xác của việc xóa: saved password/pairing local, và điều gì vẫn còn trên Mac nếu đúng với behavior.
- Delete là destructive, Cancel secondary. Không đổi vị trí mặc định theo cách gây nhầm quyết định; dùng role/nền tảng phù hợp. Giữ keyboard/accessibility default action an toàn.

### 7.6. Orb scanner / pairing

- Camera hoặc black neutral canvas hiển thị đúng với camera state. Close ở safe area trên trái; các overlay không che vùng nhận diện.
- Orb/reticle guide nằm gần vùng trung tâm, giữ kích thước phù hợp khoảng cách scan; nếu reticle là phần UI guide, dùng nét neutral không quá sáng và không thêm marker dữ liệu.
- Các trạng thái chính: camera unavailable, permission denied, searching, detected/decoding, pairing request, success, timeout, cancelled, error; chỉ hiển thị state được hệ thống xác nhận.
- Camera unavailable: thông báo “No camera available” + Close hoặc nhánh nhập địa chỉ khi tồn tại; không để người dùng tưởng đang scan thật.
- Searching/decoding: motion feedback mềm, không flicker. Không hiển thị progress % giả nếu tiến độ không đo được.
- Giữ nguyên quyền camera, pairing security, code verification, fallback manual address. Không thay đổi thuật toán decode trong UI refactor.

### 7.7. Remote control viewer

- `viewerCanvas = #000000` để video/screen content là trung tâm. Không nhuộm màu stream.
- Toolbar floating compact trên nền neutral graphite có contrast, icon-only control với label/tooltip. Device name, connection status, nút keyboard/app switching/pointer/more giữ đúng capability thật.
- Disconnect có màu đỏ semantic hoặc confirmation phù hợp hành vi hiện hữu. Không dùng đỏ cho nút đóng bình thường nếu không thực sự ngắt phiên.
- Khi toolbar collapsed, giữ device label/status và affordance mở lại rõ ràng.
- Banner cảnh báo authentication/unencrypted/network nếu app phát hiện: có icon amber và text đủ đọc; không che nội dung quan trọng, không biến mất trước khi người dùng có cơ hội hiểu.
- iPad hỗ trợ bố cục ngang, toolbar không nằm trong vùng cử chỉ hệ thống, kiểm tra với bàn phím và pointer.

---

## 8. Screen specification — macOS

### 8.1. Menu bar popover

```text
Screon                             [ Pair ]
● A device is using this Mac

[ iPad ]  Alice’s iPad Pro      Disconnect
──────────────────────────────────────────
[icon]  Open Screon                     ⌘O
[icon]  Settings                        ⌘,
[icon]  Quit Screon                     ⌘Q
```

- Nền `surfaceRaised`, khoảng 320–380 pt rộng, title 16–18 semibold, Pair primary.
- Status trực tiếp dưới title. Connected row chứa device name + Disconnect secondary khi đang kết nối. Nếu không có device, hiển thị empty text ngắn.
- Nếu “Ready, with limits” hoặc startup lỗi: amber + warning row có chevron/action nếu có màn khắc phục. Không dùng xanh lá cho hạn chế.
- Menu actions có layout ngang đồng nhất, keyboard shortcut căn phải; shortcut phải là giá trị đang thực sự đăng ký trong app.
- Quit không phải destructive màu đỏ mặc định, trừ khi behavior cụ thể cần cảnh báo.

### 8.2. Main window — Overview

- Sidebar: Screon / Overview / Devices / Permissions / Settings. Pair a Device đặt tại vùng dễ thấy, thường đáy sidebar hoặc header nếu layout hiện tại phù hợp.
- Main area: header “Overview”; status summary trên một panel (icon/visual neutral nhỏ, title trạng thái, 1–2 dòng primary detail).
- “This Mac”: grouped rows Screen Sharing, App Mode, permissions, lỗi/cảnh báo; trailing status và actionable controls Turn on / Review / Try again nếu app hỗ trợ.
- Tránh blank square không chứa thông tin hoặc chỉ giữ để trang trí: có thể bỏ hoặc thay bằng visual gọn có mục đích thực tế.
- Kích thước cửa sổ tham khảo: 760×520 pt hoặc lớn hơn; không ép minimum vượt khả năng thực tế của app. Khi hẹp, cho main scroll, giảm padding và sidebar theo navigation strategy; không cắt status/action.
- Light/Dark đều dùng cùng layout semantic, không tạo hai giao diện khác logic.

### 8.3. Devices, Permissions, Settings

- Devices row/card: device icon, name, status, detail ghép đôi, Disconnect nếu active, More menu. Không thêm hành động không được hỗ trợ.
- Context menu Rename/Remove. Delete/Remove dùng destructive text và xác nhận hệ quả nếu cần.
- Permissions: mô tả permission thiếu bằng text + amber, nút Review/Open Settings khi đúng flow. Không giả định những permission không có trong code.
- Settings: grouped rows, native feel, helper text chỉ khi người dùng cần hiểu điều kiện hoặc hậu quả.

### 8.4. Pairing request / approval

- Title: `Pair “Device name” with this Mac?`.
- Hero icon shield/connection neutral; code yêu cầu đối chiếu dùng số monospaced, semibold, 42–54 pt, rõ hai cụm `123 456`.
- Copy xác minh: “Do these digits match the device?” + mô tả khả năng thấy và điều khiển cửa sổ đúng với quyền thực tế.
- Countdown: “Denied automatically in 99 s” nếu logic hiện tại dùng timeout đó; cập nhật theo nguồn trạng thái thực, không tự tạo giá trị 99 giây cố định.
- “Deny” là secondary và “They match” là primary chỉ khi user được phép xác nhận. Không làm giảm khả năng nhìn thấy Deny, không auto-approve, không biến mã thành decoration.
- Với request không có code: hiển thị title, mô tả, trạng thái/timer và Deny/Approve như flow thực tế; disabled nếu chưa sẵn sàng. Không hợp nhất hai kiểu xác thực bằng suy đoán.

### 8.5. Manual pairing

- Title “Pair without a camera”; mô tả nhập địa chỉ trong Screon trên iPhone/iPad.
- Panel grouped rows: Address, Address (VPN), Port, theo dữ liệu thật; giá trị monospaced, có thể copy từng giá trị nếu flow hỗ trợ.
- Timeout/expiration đọc từ pairing request, không hard-code.
- “Use the orb” và “Cancel” giữ khả năng chuyển phương thức/hủy; không tạo màu nhấn phụ.
- Các giá trị IP/host trong mockup chỉ là dữ liệu minh họa; không ghi chúng vào logic sản phẩm.

### 8.6. Pair success / failure

- Success: background pairing neutral; Orb hoặc feedback hiện có; title “Paired with [device]”. Không thêm glow xanh ngọc.
- Hành động: Undo (tertiary), Pair another (secondary), Done (primary) nếu hiện có.
- Failure: icon amber/red, giải thích lỗi nếu có, Retry/Cancel theo capability. Không dùng “Paired” trước khi trạng thái thật được xác nhận.

---

## 9. Motion và interaction

Motion phải tăng clarity, không làm giao diện bận rộn hoặc ảnh hưởng độ trễ remote session. Durations dưới đây là baseline, không áp vào renderer/optical protocol nếu chưa benchmark.

| Interaction | Thời lượng | Easing / behavior |
|---|---:|---|
| Hover transition | 100–140 ms | ease-out |
| Press/release | 80–120 ms | ease-out, optional touch scale 0.98 |
| Selection | 120–180 ms | ease-in-out, không spring lớn |
| Sheet/popover | 200–280 ms | hệ thống hoặc spring rất nhẹ |
| Content state change | 150–200 ms | fade/short translate 4–8 pt nếu hữu ích |
| Progress spinner | system | không strobe, không giả % |
| Remote viewer toolbar expand/collapse | 150–220 ms | opacity + layout transition, không ảnh hưởng stream |

- System Reduce Motion: giảm/loại scale và translate, dùng fade ngắn hoặc cập nhật trực tiếp, giữ feedback đủ rõ và không can thiệp vào luồng pairing.
- Pairing Orb motion có đặc tả renderer riêng, không được vô tình đổi tần số, phase, luminance hoặc thêm animation vào payload quang học do thay theme.
- Không dùng animation loop trang trí trên các màn bình thường. Không tạo flicker hoặc pulsing gây phân tâm.
- Không animate mỗi frame streaming thông qua UI state hoặc trigger layout liên tục; giữ UI controls tách khỏi update video khi khả thi.

---

## 10. Accessibility & interaction requirements

- VoiceOver: label cho mọi icon-only control, status có label đầy đủ, code ghép đôi được đọc rõ thành các cụm số, device card group hợp lý.
- Focus order: header → thông tin chính → action; modal focus được giới hạn trong modal khi phù hợp, trả focus về trigger khi đóng.
- Keyboard macOS: Tab traversal, focus ring neutral rõ, shortcuts đúng đăng ký, Escape hủy ở những ngữ cảnh phù hợp. Không tự gán Enter để approve pairing khi cần đối chiếu mã.
- iPad: hỗ trợ keyboard/pointer, Split View/Stage Manager nếu layout app hỗ trợ, xử lý chiều rộng thay đổi.
- Dynamic Type: test các cỡ lớn, hỗ trợ wrap, vertical buttons và scroll. Không thu nhỏ chữ để giữ bố cục.
- Color independence: trạng thái luôn có text/icon khác biệt. Chấm màu và indicator không phải tín hiệu duy nhất.
- Contrast: đo trên Light/Dark, Increase Contrast, pressed/hover/disabled/focus state; không để divider mờ làm mất ranh giới trường nhập.
- Reduce Transparency: thay những bề mặt blur bằng nền solid tương phản.
- Haptic feedback nhẹ chỉ khi hữu ích và theo khả năng hệ thống, không tạo haptic liên tục khi scan.
- Localized strings: dự trù ít nhất 30% độ dài tăng thêm cho label; không dựa vào cắt text để tránh layout vỡ.

---

## 11. Implementation architecture (đề xuất SwiftUI)

### 11.1. Tách hệ thống theo ba lớp

1. **Primitive tokens:** color values, spacing, radius, typography, icon size, duration.
2. **Semantic tokens:** canvas/surface/text/action/status/focus theo Light và Dark. UI chỉ dùng vai trò semantic để không bị hard-code.
3. **Components và screens:** ButtonStyle, Card, Row, StatusIndicator, Fields, SheetHeader, SidebarItem, banner; dùng chung nơi phù hợp, biến thể platform-specific khi cần.

Cấu trúc thư mục minh họa (không giả định source code hiện tại):

```text
DesignSystem/
  Tokens/
    ColorTokens.swift
    SpacingTokens.swift
    TypographyTokens.swift
    RadiusTokens.swift
    MotionTokens.swift
  Components/
    ScreonButtonStyle.swift
    ScreonIconButton.swift
    DeviceCard.swift
    DeviceStatusView.swift
    ScreonTextField.swift
    SettingsRow.swift
    WarningBanner.swift
    SheetHeader.swift
    SidebarItem.swift
  Platform/
    iOS/
    macOS/
  Previews/
    DesignSystemGallery.swift
```

- Có thể dùng asset catalog có Any/Dark variants, hoặc token resolver theo `ColorScheme` và environment accessibility. Dùng một nguồn sự thật cho token, không tách logic theme lặp lại mỗi view.
- Appearance System / Light / Dark đi theo luồng chọn theme hiện tại và lưu preference nếu app đang hỗ trợ; tất cả token phải resolve nhất quán khi appearance thay đổi.
- Không thay native sheet/menu/controls bằng custom chỉ để đổi màu nếu native control bảo toàn accessibility và đáp ứng design. Custom styles dùng khi cần nhất quán hoặc hành vi mà native không thể đáp ứng.
- Các chức năng/logic data giữ nguyên. View nhận state/intent; không đoán trạng thái kết nối qua màu hoặc animation.
- Pairing renderer và decoding không dùng màu UI theo appearance; tách palette UI khỏi optical/rendering configuration, trừ khi có yêu cầu chuyên biệt đã kiểm thử.

### 11.2. State model đề xuất cho giao diện

```swift
// Pseudocode về cách biểu diễn state, không phải code tích hợp đã kiểm thử.
enum DevicePresentationState {
    case unknown, offline, available, connecting, connected
    case limited, failed
}

enum ScreonButtonVariant {
    case primary, secondary, tertiary, outline, destructive
}
```

Các case thực tế phải map từ state model hiện hữu. Ví dụ Screen Sharing capability có thể Off trong khi discovery vẫn Available; không gộp chúng thành một cờ Boolean. Pairing approval chỉ Enabled theo đúng điều kiện xác thực. Không tạo logic mới thay cho source of truth.

### 11.3. Migration strategy

1. Inventory các màn hình và tất cả color usage hiện tại (bao gồm background, settings, tint, overlay, selection, toolbar, focus, alert, empty state).
2. Tạo token layer và theme gallery: Light/Dark, mỗi component với default/hover/pressed/selected/disabled/loading/error/focus.
3. Thay UI accent teal bằng semantic neutral; tránh thay toàn bộ màu bằng find/replace vì có thể phá màu renderer, video, trạng thái hoặc asset khác.
4. Chuẩn hóa button/icon/card/input/list/sidebar và group spacing. Sau đó migrate từng screen sử dụng component chung.
5. Hoàn thiện modal, Pair / manual / approval / error / success, viewer controller. So sánh behavior trước/sau.
6. Test touch + keyboard + pointer + accessibility trên các kích thước, Dark/Light/System và cảnh báo hệ thống.
7. Kiểm tra ảnh chụp trước/sau, contrast, text clipping, gesture, keyboard overlay. Benchmark pairing và remote performance, xác nhận regression không xuất hiện trước release.

---

## 12. QA checklist / Acceptance criteria

### Visual

- [ ] Không còn teal/cyan/mint trên UI chrome, nền, button, icon, toggle, focus, selection, dialog; không nhầm với semantic status green hoặc nội dung remote screen.
- [ ] Tất cả màn hình Light/Dark dùng cùng semantic token; không có background ám xanh.
- [ ] Primary CTA dễ nhận ra bằng đen/trắng, không tạo nhiều CTA cạnh tranh trong một bước.
- [ ] Không có outline dư thừa, card chồng border, font quá nhỏ hoặc shadow trang trí.
- [ ] Icon family nhất quán, không mất nét ở 18 pt.
- [ ] Khoảng cách, padding, radius đúng token; resize không gây clip, overflow hoặc overlap.

### Functional

- [ ] Device state đúng theo nguồn dữ liệu; Available/Connected/Limited/Offline không bị đánh đồng.
- [ ] Screen/App Mode, Edit, Delete, Settings, Pair/Approve/Deny, manual pairing, Undo, Disconnect giữ behavior hiện có.
- [ ] Login error, security/network warnings và permission explanation vẫn đúng, không mất thông tin cần thiết.
- [ ] Không thay đổi logic xử lý timeout, xác minh mã, permissions, hoặc giao thức kết nối do refactor UI.
- [ ] Viewer nội dung stream giữ nguyên; toolbar không che thao tác thiết yếu.
- [ ] Không hard-code device name, code, IP, status, số lượng thiết bị hay timeout từ mockup.

### Accessibility / platforms

- [ ] iPhone compact và lớn, iPad portrait/landscape/window resize, macOS window nhỏ/lớn và Retina/non-Retina nếu hỗ trợ.
- [ ] System appearance đổi khi app đang mở, manual Light/Dark override đúng preference.
- [ ] Dynamic Type lớn, VoiceOver, keyboard tab, focus visibility, Increase Contrast, Reduce Motion/Transparency.
- [ ] Hit target touch đủ lớn; icon-only buttons đọc đúng label; trạng thái không chỉ phụ thuộc màu.
- [ ] Contrast đo được đáp ứng mục tiêu và lỗi không chỉ thể hiện bằng border màu đỏ.

### Pairing & performance

- [ ] Camera scan và Orb không đổi sai về motion, layout quang học, luminance/encoding; UI overlay không can thiệp detector.
- [ ] Pairing success/timeout/failure/camera unavailable hiển thị đúng và đủ hành động phục hồi.
- [ ] Giữ nguyên tiêu chí benchmark/độ chính xác/latency hiện hành của dự án, thực hiện test trước/sau khi refactor; nếu có thay palette renderer, phải test thêm trên camera thật.
- [ ] Không tăng chi phí rendering/video streaming đáng kể vì glow, blur hoặc UI layout updates thừa.

---

## 13. Prompt thực thi dành cho đội thiết kế / coding agent

> Redesign Screon using the Graphite Monochrome Design System. Replace every teal, cyan, mint, or aqua UI accent and tinted surface with adaptive neutral graphite tokens. Light mode uses off-white and white surfaces with near-black primary actions; dark mode uses graphite surfaces with near-white primary actions. Preserve semantic green for actual availability/connection, amber for warnings, and red for errors/destructive actions. Standardize original outline icons, button hierarchy, spacing, card design, typography, settings groups, sheets, menu popovers, macOS sidebar, pairing dialogs, and remote-viewer controls. Retain all existing features, permissions, security warnings, connection states, keyboard shortcuts, and workflows. Do not alter optical pairing encoding/decoding, renderer mechanics, streaming behavior, or actual stream pixels merely to implement the visual theme. Treat the pairing orb as the only distinctive visual highlight; any renderer palette change requires independent validation. Use adaptive native-scale layouts and accessible controls across iOS, iPadOS, macOS, Light/Dark/System, keyboard, pointer, VoiceOver, Dynamic Type, and Reduce Motion. Avoid decorative text, redundant outlines, excessive shadow, gradients, and glass effects. Implement semantic tokens and reusable components rather than per-screen hard-coded styling. Validate the real app with screenshots, component states, functionality, accessibility, and pairing/performance regression tests before release.

---

## 14. Phạm vi và quyết định cần xác nhận

- Bảng màu neutral, khoảng cách, kích thước, radius, layout variant và motion timings được đề xuất từ concept visual; chưa đo trực tiếp từ source code hay thiết bị thật.
- Màu trạng thái xanh lá chỉ được giữ cho status có nghĩa, khác với màu xanh ngọc bị loại bỏ. Nếu muốn monochrome tuyệt đối, có thể thay indicator xanh bằng dấu kiểm neutral + status text, nhưng vẫn cần phân biệt warning/error dễ đọc.
- Mockup chỉ là định hướng, không phải pixel-perfect spec hoặc bằng chứng cho chức năng. Các khác biệt về platform, API và state phải được xác nhận khi tích hợp.
- Không phát hành hoặc tuyên bố production-ready trước khi QA xác minh tất cả tiêu chí phù hợp với app hiện tại.

**Tóm tắt:** Screon cần trở thành một utility chuyên nghiệp với UI trung tính, hệ thống màu semantic, component ít nhiễu, độ tương phản cao, tính nhất quán đa nền tảng. Bản sắc thị giác đến từ Pairing Orb và ngôn ngữ hình học/icon riêng, không đến từ màu xanh ngọc.
