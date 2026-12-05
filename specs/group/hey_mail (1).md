# Детайлна софтуерна архитектура и принцип на работа (HEY Mail модел)

Този документ описва вътрешната софтуерна архитектура, домейновата логика и принципа на работа на пощенска платформа от типа на **HEY.com**, проектирана така, че да служи като директна спецификация за разработка.

---

## 1. Архитектурна парадигма: Модулен монолит с реактивен поток

Вместо разпределени микросървиси, системата използва **Модулен монолит (Modular Monolith)**, разделен на строго изолирани домейнови контексти (Bounded Contexts), които комуникират чрез вътрешни събития и опашки:

1. **`MailIngress` (Входящ протоколен слой):** Приема суровия SMTP трафик, валидира мрежовата репутация и автентикацията (`SPF/DKIM/DMARC`), и записва оригиналния `.eml` пакет.
2. **`ContentSanitizer` (Парсинг и сигурност):** Разбива MIME дървото, отделя прикачените файлове, санитизира HTML кода и премахва тракинг пиксели (Spy Pixels).
3. **`ScreeningEngine` (Контрол на достъпа и рутинг):** Изпълнява бизнес логиката за подателите (*The Screener*) и разпределя писмата по потоци (*Imbox*, *The Feed*, *The Paper Trail*).
4. **`ThreadWorkspace` (Управление на нишки и работен поток):** Управлява `Topics`, обединяването на нишки (*Merge*), преименуването, *Reply Later*, *Set Aside* и пълнотекстовото търсене.
5. **`MailEgress` (Изходящ слой):** Генерира стандартни MIME съобщения, подписва ги с DKIM, управлява опашките за изпращане и обработва върнатите грешки (Bounces/DSN).
6. **`Presentation` (UI и реално време):** Сървърно рендерирани изгледи (HTML-over-the-wire), които реагират в реално време на промени в базата данни.

---

## 2. Цялостна Mermaid диаграма на софтуерната архитектура

```mermaid
flowchart TB
    subgraph External [Външен свят]
        SenderMTA[Външен пощенски сървър]
        RecipientMTA[Получаващ пощенски сървър]
        Browser[Уеб / Мобилен клиент]
    end

    subgraph IngressLayer [1. MailIngress - Протоколна граница]
        SMTPListener[SMTP/TLS Listener Port 25]
        EdgeGuard[Edge Guard: RBL, PTR, Rate Limit, Greylisting]
        AuthValidator[Auth Validator: SPF, DKIM, DMARC]
        RawWriter[Stream Writer -> Immutable Storage]
        SMTPListener --> EdgeGuard --> AuthValidator --> RawWriter
    end

    subgraph StorageInfra [Инфраструктурно съхранение]
        S3[(Object Storage S3/MinIO\nСурови .eml & Attachments)]
        PG[(PostgreSQL\nUsers, Clearances, Topics, Messages, FTS)]
        Cache[(In-Memory Cache / ETS\nRecipients, RateLimits, Sessions)]
    end

    subgraph CoreDomain [2. Ядро на бизнес логиката - Modular Monolith]
        JobQueue[[Persistent Job Queue / Pipeline]]
        
        subgraph SanitizerCtx [ContentSanitizer]
            MIMEParser[MIME Tree Parser]
            PrivacyFilter[HTML Sanitizer & Spy Pixel Blocker]
            AttachmentExtractor[Attachment Extractor]
        end

        subgraph ScreeningCtx [ScreeningEngine]
            ClearanceLookup{Clearance State Lookup}
            ScreenerQueue[The Screener Queue]
            StreamRouter[Stream Router: Imbox / Feed / Paper Trail]
        end

        subgraph WorkspaceCtx [ThreadWorkspace]
            ThreadMatcher[Topic Matcher: Message-ID / References]
            WorkflowActions[Actions: Reply Later, Set Aside, Merge, Rename]
            SearchIndexer[Full-Text Search Indexer]
        end
    end

    subgraph EgressLayer [3. MailEgress - Изходяща поща]
        OutboundQueue[[Outbound Retry Queue]]
        MIMEBuilder[MIME Builder & DKIM Signer]
        MXSender[MX Delivery Pool + Bounce Listener]
    end

    subgraph PresentationLayer [4. Presentation - UI в реално време]
        PubSub((Internal Event Bus / PubSub))
        ServerUI[Server-Rendered Reactive UI\nLiveView / Hotwire]
    end

    %% Потоци на данни
    SenderMTA -->|SMTP| SMTPListener
    EdgeGuard <--> Cache
    RawWriter -->|Write .eml| S3
    RawWriter -->|Enqueue IngestionJob| JobQueue

    JobQueue --> MIMEParser
    MIMEParser --> PrivacyFilter
    MIMEParser --> AttachmentExtractor
    AttachmentExtractor -->|Save blobs| S3

    PrivacyFilter --> ClearanceLookup
    ClearanceLookup <--> PG
    ClearanceLookup -->|Status: Unknown| ScreenerQueue
    ClearanceLookup -->|Status: Approved| StreamRouter
    ClearanceLookup -->|Status: Blocked| Drop([Silent Drop])

    ScreenerQueue --> ThreadMatcher
    StreamRouter --> ThreadMatcher
    ThreadMatcher <--> PG
    ThreadMatcher --> SearchIndexer
    SearchIndexer --> PG

    ThreadMatcher -->|Notify UI| PubSub
    PubSub <--> ServerUI
    Browser <-->|HTTP / WebSocket| ServerUI
    ServerUI <--> WorkflowActions
    WorkflowActions <--> PG

    ServerUI -->|Compose & Send| OutboundQueue
    OutboundQueue --> MIMEBuilder
    MIMEBuilder --> MXSender
    MXSender -->|SMTP + DKIM| RecipientMTA
    MXSender -.->|DSN Bounce| JobQueue
```

---

## 3. Принцип на работа: Постъпков жизнен цикъл (Sequence Diagram)

За да построиш правилно софтуерната логика, процесът се разделя на **синхронна фаза** (докато външният сървър чака отговор по SMTP) и **асинхронна фаза** (вътрешна обработка и UI обновления).

```mermaid
sequenceDiagram
    autonumber
    participant Ext as Външен MTA
    participant Edge as MailIngress (SMTP Edge)
    participant Cache as Memory Cache (ETS)
    participant S3 as Object Storage (S3)
    participant Q as Job Queue
    participant Worker as Ingestion Worker
    participant DB as PostgreSQL
    participant UI as Reactive UI (PubSub)

    Note over Ext, Edge: ФАЗА 1: Синхронна SMTP сесия
    Ext->>Edge: EHLO mail.sender.com + STARTTLS
    Edge->>Cache: Проверка на IP Rate Limit и RBL
    Ext->>Edge: MAIL FROM: <alice@sender.com>
    Ext->>Edge: RCPT TO: <bob@ourdomain.com>
    Edge->>Cache: Съществува ли адрес bob@ourdomain.com?
    alt Невалиден получател
        Edge-->>Ext: 550 5.1.1 User unknown (Край на сесията)
    else Валиден получател
        Edge-->>Ext: 250 OK
        Ext->>Edge: DATA (Поток от байтове на писмото)
        Edge->>Edge: Проверка на SPF, DKIM, DMARC и Spam Score
        alt Провал на DMARC (reject) или висок Spam Score
            Edge-->>Ext: 550 5.7.1 Message rejected
        else Валидно съобщение
            Edge->>S3: Стрийминг запис на суровия .eml файл
            Edge->>Q: Публикуване на събитие {s3_key, recipient_id, auth_meta}
            Edge-->>Ext: 250 2.0.0 OK Queued for delivery
        end
    end

    Note over Q, UI: ФАЗА 2: Асинхронна обработка и рутинг
    Q->>Worker: Взимане на задача за обработка
    Worker->>S3: Изчитане на суровия .eml
    Worker->>Worker: MIME парсинг + HTML санитизация (премахване на Spy Pixels)
    Worker->>S3: Запис на извлечените прикачени файлове
    Worker->>DB: Проверка в таблица CLEARANCES за (bob_id, alice@sender.com)

    alt Подателят е BLOCKED
        Worker->>DB: Запис на системен лог (тихо отхвърляне)
    else Подателят е UNKNOWN (Първи контакт)
        Worker->>DB: Създаване на Clearance (status: pending)
        Worker->>DB: Създаване/обновяване на Topic (stream: screener)
        Worker->>UI: Broadcast: "Ново писмо в The Screener" (без push нотификация)
    else Подателят е APPROVED
        Worker->>DB: Намиране или създаване на Topic по In-Reply-To / References
        Worker->>DB: Запис на Message в съответния поток (imbox / feed / paper_trail)
        Worker->>UI: Broadcast: Обновяване на интерфейса в реално време
        opt Ако потокът е IMBOX
            Worker->>UI: Изпращане на Push / Email нотификация към Bob
        end
    end
```

---

## 4. Детайлна вътрешна логика по модули

### 4.1. Алгоритъм за групиране в нишки (Thread Matching Logic)
Когато пристигне ново съобщение, модулът `ThreadWorkspace` решава дали то е част от съществуващ разговор (`Topic`) или започва нов, по следния приоритетен ред:

1. **Търсене по `In-Reply-To` хедър:** Проверява се дали в таблицата `messages` съществува запис с `message_id_header`, съвпадащ с `In-Reply-To` на новото писмо. Ако има — новото писмо се прикача към неговия `topic_id`.
2. **Търсене по `References` хедър:** Ако директният родител липсва, системата обхожда списъка с ID-та в `References` отзад напред и търси първото съвпадение в базата.
3. **Fallback по нормализирано заглавие и участници:** Ако липсват стандартни хедъри (често при автоматични системи), се премахват префиксите (`Re:`, `Fwd:`, `Fw:`), нормализира се текстът и се търси активен `Topic` между същите участници през последните 30 дни.
4. **Създаване на нов `Topic`:** Ако няма съвпадение, се създава нов `Topic`, който наследява целевия поток (`stream`) от правилото на подателя в `Clearances`.

### 4.2. Алгоритъм за санитизация и премахване на Spy Pixels
Преди HTML съдържанието на писмото да бъде записано в полето `sanitized_html` и показано на потребителя, `ContentSanitizer` изпълнява три преминавания върху DOM дървото:

1. **Структурна санитизация (Allowlist):** Премахват се всички `<script>`, `<iframe>`, `<object>`, `<embed>`, `<form>`, `<meta http-equiv>` тагове и `on*` JavaScript атрибути (`onload`, `onerror`, `onclick`).
2. **Детекция на тракинг пиксели:**
   * Откриват се `<img>` тагове с размери `width <= 3` и `height <= 3` (или CSS `display:none` / `opacity:0`).
   * Проверяват се URL адресите на изображенията срещу списък с известни тракинг домейни и шаблони (напр. `/track/open`, `/pixel.gif`, уникални UUID параметри без разширение на изображение).
   * Намерените пиксели се премахват напълно от HTML-а, а броят им се записва в метаданните на съобщението (за да може UI да покаже индикатор *"Блокирани 2 тракера"*).
3. **Пренаписване на легитимните външни изображения (Image Proxy):** Всички останали `<img>` тагове се пренаписват от `https://external.com/photo.jpg` към вътрешен подписан URL `https://proxy.ourdomain.com/img/<hmac_token>`. При отваряне на писмото сървърът изтегля картинката от името на платформата, скривайки IP адреса и User-Agent-а на потребителя.

### 4.3. Логика на потребителските действия върху нишките (`WorkflowActions`)
За разлика от IMAP, където местенето на писмо променя физическата му папка, тук всички операции са **атомарни SQL транзакции** върху `topics` и `clearances`:

* **Смяна на поток на подател (напр. от `Imbox` към `The Feed`):**
  * Обновява `clearances.destination = 'feed'` за този подател.
  * По избор на потребителя обновява `topics.stream = 'feed'` за всички минали нишки от същия подател.
* **Reply Later / Set Aside:**
  * Управляват се чрез булеви флагове и timestamp полета (`reply_later_at`, `set_aside_at`) в таблицата `topics`. Нишката остава в своя основен поток, но се появява в съответния работен стек.
* **Merge Threads (Обединяване на нишки):**
  * При обединяване на `Topic B` в `Topic A`, всички редове в `messages` с `topic_id = B` се обновяват на `topic_id = A`, преизчислява се `last_message_at` на `Topic A`, а `Topic B` се изтрива.

---

## 5. Диаграма на състоянията на едно съобщение и нишка (State Lifecycle)

```mermaid
stateDiagram-v2
    direction LR

    state "1. Входящ транспорт" as Transport {
        [*] --> SmtpReceiving: TCP/TLS Connect
        SmtpReceiving --> SmtpRejected: Invalid Recipient / RBL / DMARC Fail
        SmtpReceiving --> RawPersisted: Validated & Saved to S3
    }

    state "2. Приложна обработка" as Processing {
        RawPersisted --> ParsedAndSanitized: MIME Parse + Spy Pixel Strip
        ParsedAndSanitized --> ScreenerPending: Sender Unknown
        ParsedAndSanitized --> SilentlyDropped: Sender Blocked
        ParsedAndSanitized --> StreamAssigned: Sender Approved
    }

    state "3. Потребителски работен поток" as Workspace {
        ScreenerPending --> StreamAssigned: User clicks APPROVE
        ScreenerPending --> SilentlyDropped: User clicks BLOCK

        state StreamAssigned {
            [*] --> ActiveStream: Imbox / Feed / Paper Trail
            ActiveStream --> ReplyLater: Mark "Reply Later"
            ActiveStream --> SetAside: Mark "Set Aside"
            ReplyLater --> ActiveStream: Reply Sent / Done
            SetAside --> ActiveStream: Dismiss
        }
    }
```

---

## 6. Препоръчителна структура на директориите (за Elixir / Phoenix проект)

Ако реализираш архитектурата на **Elixir**, структурата на приложението отразява директно горните контексти:

```text
lib/
├── my_mail/
│   ├── mail_ingress/              # SMTP Edge сървър, SPF/DKIM/DMARC, S3 стрийминг
│   │   ├── smtp_listener.ex
│   │   ├── smtp_session.ex        # gen_statem за SMTP протокола
│   │   ├── auth_checker.ex        # SPF, DKIM, DMARC валидация
│   │   └── ets_cache.ex           # Бързи проверки на получатели и rate limits
│   │
│   ├── content_sanitizer/         # Парсинг и сигурност
│   │   ├── mime_parser.ex         # Връзка към Rustler NIF или Elixir парсер
│   │   ├── spy_pixel_blocker.ex   # HTML санитизация и премахване на тракери
│   │   └── image_proxy.ex         # HMAC подписване на външни изображения
│   │
│   ├── screening_engine/          # Контрол на подателите (The Screener)
│   │   ├── clearance.ex           # Ecto схема (pending / approved / blocked)
│   │   └── router.ex              # Разпределение към Imbox / Feed / Paper Trail
│   │
│   ├── thread_workspace/          # Нишки, търсене и работни потоци
│   │   ├── topic.ex               # Ecto схема за нишки
│   │   ├── message.ex             # Ecto схема за съобщения
│   │   ├── thread_matcher.ex      # Алгоритъм по In-Reply-To / References
│   │   └── workflow.ex            # Reply Later, Set Aside, Merge, Rename
│   │
│   └── mail_egress/               # Изходяща доставка
│       ├── delivery_worker.ex     # Oban worker с exponential backoff
│       ├── dkim_signer.ex         # Подписване на изходящи писма
│       └── bounce_handler.ex      # Обработка на DSN съобщения
│
└── my_mail_web/                   # Presentation слой (Phoenix LiveView)
    ├── live/
    │   ├── screener_live.ex       # Интерфейс за одобрение на податели
    │   ├── stream_live.ex         # Imbox, The Feed, The Paper Trail
    │   └── topic_live.ex          # Преглед на нишка и Reply Later панел
    └── controllers/
        └── image_proxy_controller.ex
```