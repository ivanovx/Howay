# Технически анализ: Функционалност и архитектура на пощенска платформа (тип HEY.com)

Този документ описва продуктовата функционалност, домейновия модел и сървърната архитектура на самостоятелна пощенска платформа, изградена като пълноценна алтернатива на класическите IMAP/SMTP клиенти.

## 1. Основна концепция и продуктова философия

Класическата електронна поща страда от два системни проблема:

1. **Липса на контрол на входа:** Всеки, който знае имейл адреса ви, може директно да изпрати съобщение в основната ви пощенска кутия и да предизвика известие.
2. **Плосък модел на съхранение:** Всички писма (важна кореспонденция, бюлетини, фактури, спам) попадат в един общ списък (`INBOX`), моделиран около остарели IMAP папки и флагове.

Архитектурата тип **HEY** решава тези проблеми, като **премахва поддръжката на външни клиентски протоколи (IMAP/POP3)** и контролира целия жизнен цикъл на съобщението — от приемането му по SMTP на границата на сървъра до рендерирането му в интерфейса.

---

## 2. Ключова функционалност (Продуктов слой)

### 2.1. The Screener (Предварителен филтър на податели)

* Всяко писмо от непознат до момента подател **не влиза директно в пощенската кутия** и не генерира push известие.
* Подателят попада в специална опашка (*The Screener*), където потребителят взима еднократно решение:
  * **Одобри (Approve):** Подателят получава право да пише на потребителя и се насочва към избран поток.
  * **Блокирай (Block):** Всички бъдещи писма от този адрес се отхвърлят тихо на ниво сървър, без да достигат до потребителя.

```mermaid
stateDiagram-v2
    [*] --> IncomingEmail: Входящо писмо от адрес X
    IncomingEmail --> CheckClearance: Проверка на (user_id, sender)
    
    CheckClearance --> Pending: Няма запис (Нов подател)
    CheckClearance --> Approved: Статус = Approved
    CheckClearance --> Blocked: Статус = Blocked
    
    state Pending {
        [*] --> TheScreener: Опашка за одобрение (без push нотификация)
    }
    
    TheScreener --> Approved: Потребителят натиска "Да"
    TheScreener --> Blocked: Потребителят натиска "Не"
    
    state Approved {
        [*] --> RoutingRule
        RoutingRule --> Imbox: Лична/важна поща (с нотификации)
        RoutingRule --> TheFeed: Бюлетини/новини (без нотификации)
        RoutingRule --> ThePaperTrail: Фактури/разписки (без нотификации)
    }
    
    Blocked --> [*]: Тихо отхвърляне (без известие)
```

### 2.2. Трите основни потока на внимание (Streams)

Вместо потребителски папки, одобрените податели се маршрутизират автоматично към един от три специализирани потока:

* **Imbox (Important Box):** Важна лична или работна кореспонденция, изискваща внимание и отговор. Единственият поток с активни известия по подразбиране.
* **The Feed:** Бюлетини, абонаменти, новини и съдържание за четене. Представя се като непрекъснат поток (подобно на социална мрежа или RSS), без известия.
* **The Paper Trail:** Фактури, разписки, потвърждения на поръчки, билети и системни известия. Съхранява се подредено за справки, без да прекъсва потребителя.

### 2.3. Инструменти за работен процес (Workflow Features)

* **Reply Later (Отговори по-късно):** Маркира нишки, изискващи по-задълбочен отговор, и ги групира в отделен работен панел (Focus Mode), позволяващ отваряне и писане по няколко писма едновременно.
* **Set Aside (Отдели настрана):** Временно изваждане на важна информация (напр. бордна карта, адрес или код за достъп) в леснодостъпен стек на екрана.
* **Merge Threads & Rename Subject:** Обединяване на разпокъсани имейл нишки в една обща тема и преименуване на заглавията на нишките за по-лесно търсене, без да се променя оригиналното сурово писмо.
* **Clip & Quote:** Избиране на конкретен пасаж от писмо и директно отговаряне с цитат, без да се влачи цялата история надолу.
* **Files View:** Централизиран изглед и търсачка за всички прикачени файлове, независимо от писмото, в което са пристигнали.

### 2.4. Вградена защита на поверителността (Privacy by Design)

* **Spy Pixel Blocking:** Сървърът анализира HTML кода на всяко входящо писмо преди рендериране и блокира/премахва скрити 1x1 тракинг пиксели и външни ресурси, които издават кога, откъде (IP адрес) и на какво устройство е отворено писмото.
* **Проксиране на изображения:** Външните изображения се зареждат през сървърите на платформата, скривайки реалния IP адрес на потребителя.

---

## 3. Архитектура на мейл инфраструктурата

Инфраструктурата е изградена като **вертикално интегриран конвейер (pipeline)**, разделен на четири логически слоя.

```mermaid
flowchart TD
    ExternalMTA[Външен MTA сървър] -->|SMTP + TLS Port 25| Edge

    subgraph Edge [1. SMTP EDGE - Мрежов периметър]
        direction TB
        E1[RBL / IP репутация, PTR & HELO проверка]
        E2[Rate Limiting & Greylisting 451]
        E3[Recipient Verification в ETS кеш]
        E4[Криптографски проверки: SPF, DKIM, DMARC]
        E5[Базов антиспам и антивирус скенер]
        E1 --> E2 --> E3 --> E4 --> E5
    end

    Edge -->|Невалидно / Спам| Reject[550 Reject прекратяване на сесията]
    Edge -->|Валидно съобщение| Handover

    subgraph Handover [2. INGESTION & STORAGE HANDOVER]
        direction LR
        S3[(Object Storage S3/MinIO\nНеизменен суров .eml)]
        Queue[[Фонова опашка\nJob Event]]
        OK[250 OK към външния сървър]
    end

    Queue -->|Асинхронна обработка| Pipeline

    subgraph Pipeline [3. APPLICATION PIPELINE - Филтри и Рутинг]
        direction TB
        P1[MIME парсинг и отделяне на прикачени файлове]
        P2[HTML санитизация и блокиране на Spy Pixels]
        P3{Clearance State Machine}
        P4[Групиране в нишки Topics & Full-Text Search]
        
        P1 --> P2 --> P3
        P3 -->|Blocked| Drop[Тихо отхвърляне]
        P3 -->|Unknown| Screener[The Screener]
        P3 -->|Approved| Streams[Imbox / The Feed / The Paper Trail]
        
        Screener --> P4
        Streams --> P4
    end

    Pipeline --> Presentation

    subgraph Presentation [4. PRESENTATION & OUTBOUND LAYER]
        direction LR
        UI[HTML-over-the-wire UI\nLiveView / Turbo в реално време]
        Outbound[Изходящ SMTP сървър\nDKIM подпис & изолирани IP пулове]
    end
```

### 3.1. Мрежов периметър (SMTP Edge / MX Layer)

* Отговаря директно на входящи TCP/TLS връзки на порт 25.
* Отсява спама и невалидните адреси **още по време на SMTP диалога** (преди връщане на код `250 OK`), за да се избегне изпращането на обратни bounce съобщения (backscatter).
* Извършва задължителни проверки по стандартите **SPF** (оторизиран IP), **DKIM** (криптографски подпис в хедърите) и **DMARC** (политика при несъответствие).

### 3.2. Съхранение на сурови данни (Immutable Raw Store)

* Всяко прието писмо се запазва в оригиналния си суров вид (`.eml` / MIME) в обектно хранилище (тип S3/MinIO).
* Това гарантира, че при бъдещи промени в парсера, санитизатора или правилата за групиране в нишки, данните могат да бъдат преизчислени без загуба на оригиналното съдържание.

### 3.3. Модел на данни (Database Schema Core)

Вместо класическа структура от папки, релационната база данни се гради около четири основни таблици:

```mermaid
erDiagram
    USERS ||--o{ CLEARANCES : defines
    USERS ||--o{ TOPICS : owns
    TOPICS ||--|{ MESSAGES : contains
    MESSAGES ||--o{ ATTACHMENTS : has

    USERS {
        uuid id PK
        string email
        string name
    }

    CLEARANCES {
        uuid id PK
        uuid user_id FK
        string sender_address
        enum status "pending | approved | blocked"
        enum destination "imbox | feed | paper_trail"
    }

    TOPICS {
        uuid id PK
        uuid user_id FK
        string subject
        enum stream "screener | imbox | feed | paper_trail"
        boolean reply_later
        boolean set_aside
        timestamp last_message_at
    }

    MESSAGES {
        uuid id PK
        uuid topic_id FK
        string message_id_header
        string sender_address
        text sanitized_html
        text plain_text
        string raw_s3_key
        timestamp received_at
    }

    ATTACHMENTS {
        uuid id PK
        uuid message_id FK
        string filename
        string content_type
        integer byte_size
        string storage_key
    }
```

### 3.4. Изходяща доставка (Outbound Infrastructure)

* Изходящите писма се обработват асинхронно през устойчива опашка с механизъм за повторни опити (exponential backoff) при временни грешки (`4xx`).
* Всяко писмо се подписва с **DKIM** и се изпраща през IP адреси с поддържана репутация и коректен **PTR (Reverse DNS)** запис.
* Отделен процес следи обратните системни съобщения (**DSN / Bounces**) и уведомява потребителя при проблем с доставката.

---

## 4. Референтна реализация върху BEAM (Elixir / Erlang)

Архитектурата пасва естествено на актьорския модел и супервайзорските дървета на **BEAM VM**:

```mermaid
graph TD
    Root[MailSystem.Application\nTop Supervisor]
    
    Root --> S1[SMTPEdge.Supervisor]
    Root --> S2[IngestionPipeline.Supervisor]
    Root --> S3[OutboundDelivery.Supervisor]

    S1 --> L1[ThousandIsland / Ranch\nTCP/TLS Listener Port 25]
    S1 --> W1[SMTP Session Workers\ngen_statem 1 процес = 1 връзка]
    S1 --> ETS[(ETS Cache\nRecipients & Rate Limits)]

    S2 --> B1[Broadway / GenStage\nBackpressure Pipeline]
    S2 --> R1[Rustler NIF DirtyCpu\nMIME & Spy Pixel Sanitizer]
    S2 --> C1[Clearance Router\nState Machine]

    S3 --> O1[Oban Persistent Queue\nPostgreSQL]
    S3 --> M1[Outbound MX Pool\nDKIM & Bounce Listener]
```

| Компонент | BEAM / OTP Примитив | Роля в системата |
| :--- | :--- | :--- |
| **SMTP Edge Listener** | `ThousandIsland` / `ranch` + `gen_statem` | Всяка входяща SMTP сесия е изолиран процес; грешка в едно писмо не засяга останалите. |
| **Fast Lookups & Rate Limit** | `ETS` (Erlang Term Storage) | Микросекундна проверка за валидни получатели, greylisting и лимити на заявки в паметта. |
| **Ingestion Pipeline** | `Broadway` / `GenStage` | Контрол на натоварването (backpressure) при пикове във входящия трафик. |
| **MIME & HTML Sanitizer** | `Rustler` (Rust NIF на `DirtyCpu`) | Бързо и безопасно парсиране на сложни MIME дървета и премахване на шпионски пиксели. |
| **Outbound & Retry Queue** | `Oban` (върху PostgreSQL) | Гарантирана персистентност на изходящи писма с устойчивост при рестарт на сървъра. |
| **Web & Real-Time UI** | `Phoenix LiveView` + `PubSub` | Сървърно рендериран интерфейс в реално време (HTML-over-the-wire), без тежък клиентски JS. |