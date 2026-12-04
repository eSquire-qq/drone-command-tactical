# Публікація демо на itch.io — що куди вписати

Усі файли лежать у `build/itch/`:

| Файл | Куди |
| --- | --- |
| `DroneCommandTactical-0.4.0-demo-windows.zip` (44 МБ) | Uploads → позначити **Windows** |
| `DroneCommandTactical-0.4.0-demo-macos.zip` (67 МБ) | Uploads → позначити **macOS** |
| `cover_630x500.png` | Cover image |
| `screenshots/01…07*.png` | Screenshots (у такому порядку) |

У кожному архіві поруч із грою є `README.txt` (як запустити, керування, uk + en) і `THIRD-PARTY-LICENSES.txt` (ліцензія рушія Godot — її вимагає MIT, прибирати не можна).

---

## Покроково

1. itch.io → **Dashboard → Create new project**.
2. Заповнити поля (готові тексти нижче):
   - **Title**: `Drone Command: Tactical (Demo)`
   - **Project URL**: `drone-command-tactical`
   - **Short description or tagline** — нижче.
   - **Classification**: Games · **Kind of project**: Downloadable
   - **Release status**: In development
   - **Pricing**: *No payments* (або *$0 or donate*, якщо хочете дати змогу підтримати)
3. **Uploads**: завантажити обидва архіви. Біля Windows-архіву поставити галочку *Windows*, біля macOS — *macOS*. Поле «Display name» можна не чіпати.
4. **Details**:
   - **Description** — англійський текст нижче (вставити як є, редактор itch розуміє такий формат; заголовки виділити кнопкою H).
   - **Genre**: Strategy
   - **Tags** (до 10): `tactical`, `real-time-strategy`, `military`, `war`, `drones`, `singleplayer`, `low-poly`, `wargame`, `rts`, `simulation`
   - **AI generation disclosure**: відповісти **Yes** і позначити те, що робилось з допомогою ШІ (код, тексти / переклад). Графіка в грі процедурна, згенерована кодом, а не нейромережею для зображень. itch вимагає чесної відповіді, за приховування можуть зняти сторінку.
   - **Custom noun**: можна лишити порожнім.
   - **Community**: *Comments* — увімкнути (там будуть відгуки).
   - **Visibility & access**: спершу **Draft**, перевірити сторінку й завантаження, потім **Public**.
5. **Cover image**: `cover_630x500.png`. **Screenshots**: `01_field.png` … `07_briefing.png`.
6. **Edit theme** (на сторінці проєкту): темний фон `#12160f`, акцент (посилання, кнопки) `#f0c45c` — у тон до гри.
7. Зберегти як Draft → відкрити сторінку → завантажити обидва архіви «як гравець» і перевірити, що качаються → Public.

**Після публікації**: у розділі *Devlog* можна викласти короткий пост «Demo 0.4.0 is out» (текст нижче) — його бачать підписники й він піднімає гру в стрічці.

---

## Short description (tagline), ≤ 100 символів

**EN** (у поле на itch):
> Command a squad through a recon drone. Real-time tactics where your soldiers think for themselves.

**UA** (якщо знадобиться):
> Командуйте підрозділом очима розвідувального дрона. Тактика, де бійці думають самі.

---

## Description (EN) — вставити в поле Description

**Drone Command: Tactical** is a real-time tactics game about commanding a small combined-arms unit through the eyes of a reconnaissance drone.

You plan the force, choose where the column goes in and give the orders. Your soldiers decide how to stay alive: they pick cover against the known threat, return fire only at what they have actually seen, drag the wounded out of the enemy's view and run out of ammunition.

**This is a free early demo. The game is in active development, and your feedback shapes it.**

### What is in the demo

- **Training** in two steps: the basics of drone and squad command, then a drone reconnaissance mission under enemy jamming.
- **Five combat missions**: a tree-line strongpoint, a hill over open ground, a farmstead you must take and then hold against a counterattack, a raid into a pine forest to destroy an ammo depot and an EW station, and a winter city district.
- **A short campaign** where losses, experience and the enemy's response carry over between battles.
- **Three difficulty levels** and changing weather.
- **Ukrainian and English.**

### What makes it different

- **You see only what the drone and your men see.** The briefing shows an aerial photo that may be out of date. Enemy jamming can cut the drone's link — fly too low over their positions and you lose it.
- **Soldiers are people, not units.** Suppression, morale, stress and personal reaction times; a squad under heavy fire stops advancing. The roster shows why a soldier is not firing and where the fire is coming from.
- **A thinking enemy.** It shifts forces to threatened sectors, withdraws under smoke with a rearguard, flies its own recon drone that guides mortar and FPV strikes, and brings up reinforcements with armour.
- **Destruction.** Craters change the ground, walls are breached, trees fall, an ammo depot goes up.

### Controls

- **WASD** fly the drone, **Q/E** turn, **mouse wheel** optical zoom, **Space** tactical pause
- **Left click** select, **right click** order (drag for a firing line)
- **1** move, **2** assault, **3** hold, **8** clear a trench or building, **9** resupply ammo
- **Z** mortar, **X** FPV drone, **C** smoke screen, **7** evacuate the wounded
- **F1** in battle shows all keys

### System requirements

- Windows 10/11 64-bit, or macOS 11 or newer (Intel or Apple Silicon)
- A graphics card with Vulkan, Metal or OpenGL 3.3
- 4 GB RAM

### Known issues

- The macOS build is not signed yet: right-click the app → **Open** → **Open**. If macOS says it is damaged, run `xattr -cr` on the app in Terminal.
- Windows SmartScreen may warn about an unknown publisher: **More info → Run anyway**.
- On small windows some roster lines can wrap.

### Feedback

Please leave a comment: what was unclear, where you got stuck, what you liked and what you did not. Every playtest report is read.

---

## Опис (UA) — якщо захочете другий блок на сторінці або окрему українську сторінку

**Drone Command: Tactical** — тактика в реальному часі: ви командуєте невеликим підрозділом очима розвідувального дрона.

Ви плануєте сили, обираєте, куди заходить колона, і віддаєте накази. Бійці самі дбають про виживання: шукають укриття від відомої загрози, стріляють лише по тому, що бачили, відтягують поранених з-під вогню й витрачають набої.

**Це безкоштовна рання демоверсія. Гра в активній розробці, і ваші відгуки її формують.**

**Що в демо:** навчання у два кроки (керування дроном і підрозділом, розвідка під РЕБ); п'ять бойових місій — лісосмуга, висота над полем, хутір із утриманням проти контратаки, рейд у ліс на склад БК і станцію РЕБ, зимовий міський квартал; коротка кампанія; три рівні складності й погода; українська та англійська.

**Чим відрізняється:** ви бачите лише те, що бачать дрон і бійці; РЕБ противника може обірвати зв'язок; бійці мають придушення, мораль, стрес і власний час реакції; противник перекидає сили, відходить під димом, має свій дрон-розвідник, міномет, FPV і підкріплення з технікою; руйнується все — від окопів до складу боєприпасів.

**Відгуки:** напишіть у коментарях, що було незрозуміло, де застрягли, що сподобалось.

---

## Devlog — перший пост (EN)

**Title:** Demo 0.4.0 is out

> The first public demo of Drone Command: Tactical is here.
>
> Two training steps, five combat missions (one of them a take-and-hold fight, one a raid to blow up an ammo depot) and a short campaign — in Ukrainian and English.
>
> New in 0.4.0: orders show exactly where each soldier will stand, men take the windows and trench you point at, a new drone recon mission, ammo resupply from vehicles, casualties dragged to cover, and a clearer HUD that tells you why a soldier is silent and where the fire comes from.
>
> This is an early demo. Tell me in the comments what was unclear or frustrating — it goes straight into the next build.
