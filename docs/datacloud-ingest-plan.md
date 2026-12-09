# Implementation plan: ส่งข้อมูลเข้า Data Cloud (สัปดาห์ 2)

สถานะ: 2026-12-09 ข้อ 1-5 เสร็จ (โหมด `off`), ข้อ 6-7 รอ Connected App และ connector ใน Data Cloud · ขอบเขต: ขั้น ④ ของ `c360-sync-flow` และการย้ายขั้น ⑤ (บันทึก watermark)

```
Scheduler (15 นาที)
  ① โหลด watermark (sap_watermark, oracle_watermark)
  ② scatter-gather: SAP adapter + Oracle LOYALTY
  ③ canonical.dwl -> customers, loyalty_members, sales_orders, rejects
  ④ บันทึก reject -> ส่งเข้า Data Cloud แยกตามแหล่ง          <- แผนนี้
  ⑤ บันทึก watermark ของแต่ละแหล่ง หลังส่งแหล่งนั้นสำเร็จ   <- ย้ายจุด
```

## 1. สิ่งที่ทำแล้ว (ก่อนเริ่ม)

| เรื่อง | การแก้ | ไฟล์ |
|---|---|---|
| Data Cloud รับ date-time เฉพาะ UTC Zulu `yyyy-MM-dd'T'HH:mm:ss.SSS'Z'` | เพิ่ม `toUtc()` และใช้กับ `last_modified` ทุก object, `sapDateTime()` คืน UTC (AUDAT `20261128` -> `2026-11-27T17:00:00.000Z`) | `dwl/Normalize.dwl`, `dwl/canonical.dwl` |
| MUnit | คาดหวังค่า UTC, เพิ่ม assert ว่า date-time ทุกตัวเป็นรูปแบบ Zulu และ `last_modified` ไม่เป็น null | `canonical-test-suite.xml`, `sap-rfc-test-suite.xml` |
| เอกสารสำหรับ consultant | รูปแบบเวลาเป็น UTC | `datacloud/README.md`, `datacloud/c360-schema.yaml` |
| Config | `ingest.mode` (off/live), `ingest.sourceName`, `ingest.chunkSize` | `config-poc.yaml` |
| Launch config | `clear_data` = NEVER แล้ว | `c360-sync-poc.launch` (ไม่อยู่ใน git) |

watermark ยังเก็บเป็นเวลาไทย `+07:00` เหมือนเดิม เพราะใช้คู่กับ `TO_TIMESTAMP_TZ` ใน Oracle ไม่ได้ส่งเข้า Data Cloud

## 2. ข้อจำกัดของ Ingestion API ที่ใช้ในการออกแบบ

| ข้อจำกัด | ค่า | ผลต่อการออกแบบ |
|---|---|---|
| ขนาด body แบบ streaming | ไม่เกิน 200 KB ต่อ request | แบ่งชุดตาม `ingest.chunkSize` |
| อัตรา request | 250 request/วินาที รวมทุก object (429 = ช้าลง) | ส่งชุดตามลำดับ ไม่ต้องขนาน, retry เมื่อ 429 |
| การประมวลผล | แบบ asynchronous ประมาณทุก 3 นาที (เอกสารเก่าเขียน 15 นาที) | `accepted: true` ไม่ได้แปลว่าข้อมูลเข้าแล้ว ต้องนับใน Data Cloud |
| ลบข้อมูล | ไม่เกิน 200 record ต่อ request | ไม่ใช้ใน POC |
| ค่า `null` แบบ streaming | เอกสารไม่ระบุ | ทดสอบตอนส่งจริงครั้งแรก (ข้อ 7) ถ้ามีปัญหาให้ตัด key ที่เป็น null ออกก่อนส่ง |

ขนาดโดยประมาณ: `sales_order` หนึ่ง record เป็น JSON ราว 300-350 byte, 300 record ต่อชุดประมาณ 100 KB เหลือที่ว่างครึ่งหนึ่ง
initial load: `sales_order` 3,000 = 10 ชุด, `customer_profile` 494 = 2 ชุด, `loyalty_member` 440 = 2 ชุด

## 3. การออกแบบ

### 3.1 Streaming ด้วย `insertObjects` แบ่งเป็นชุด

connector `mule4-sdc-connector` 1.4.0 (มีใน pom แล้ว) มี operation ที่เกี่ยวข้อง:

| Operation | ใช้ทำอะไร |
|---|---|
| `insertObjects` (parameter `sourceNameUriParam`, `objectNameUriParam`, body `{ "data": [...] }`) | ส่งแบบ streaming (เลือกใช้) |
| `createBulkJob`, `uploadDataBulkJob`, `updateBulkOperationJob` | bulk: ทางเลือกสำหรับ reload ทั้งหมดปริมาณมาก ไม่ทำใน POC |
| `queryAnsiSqlV2` | นับ record ใน Data Cloud ตอนทดสอบรับงาน |
| connection `oauth-jwt` | ใช้กับ Connected App |

ชื่อ operation และ parameter มาจาก metadata ของ connector ส่วนชื่อ tag ใน XML ต้องยืนยันใน Studio ตอนลาก component

### 3.2 ไฟล์ใหม่ `src/main/mule/datacloud-ingest.xml`

```
sub-flow dc-send-object         input: vars.dcObject (ชื่อ object), payload = array ของ record
  foreach batchSize=${ingest.chunkSize}
    choice ${ingest.mode}
      live -> until-successful (retry 429/5xx) -> sdc:insert-objects source=${ingest.sourceName} object=vars.dcObject
              body = { data: payload }
      off  -> logger "dry-run object=<obj> chunk=<n> records=<size> bytes=<size>"
  logger "<obj> sent=<total> chunks=<n>"
```

- `foreach batchSize` แบ่ง array ให้ ไม่ต้องเขียน DataWeave แบ่งเอง
- โหมด `off` log ขนาด byte ของแต่ละชุด เพื่อวัดค่าจริงแทนค่าประมาณในข้อ 2
- body เป็น `application/json` และ field name ตรงกับ `c360-schema.yaml` (ถ้าชื่อไม่ตรง Data Cloud จะ upsert เป็นแถวว่างแถวเดียว)

### 3.3 ลำดับใน `c360-sync-flow` (แทน comment "สัปดาห์ 2")

```
canonical.dwl
-> flow-ref publish-rejects                      (ข้อ 3.5)
-> try  [SAP]
     dc-send-object customer_profile  <- payload.customers
     dc-send-object sales_order       <- payload.sales_orders
     os:store sap_watermark
   error-continue: log ERROR, ไม่เลื่อน sap_watermark
-> try  [Oracle]
     dc-send-object loyalty_member    <- payload.loyalty_members
     os:store oracle_watermark
   error-continue: log ERROR, ไม่เลื่อน oracle_watermark
-> logger สรุปรอบ: sent ต่อ object, แหล่งที่ล้ม
```

กฎ watermark:
- เลื่อน watermark ของแหล่งหนึ่งเมื่อ **ทุกชุด** ของทุก object ในแหล่งนั้นส่งสำเร็จ
- SAP ล้มไม่ขวาง Oracle และกลับกัน
- ถ้าล้มกลางทาง ชุดที่ส่งไปแล้วจะถูกส่งซ้ำรอบถัดไป ใช้ได้เพราะทุก stream upsert ด้วย primary key (watermark ใช้ `>=` อยู่แล้ว)
- รอบที่ไม่มีข้อมูลใหม่ (array ว่าง) ไม่เรียก API แต่ยังเลื่อน watermark

### 3.4 Error handling (`error-handling.xml`)

| กรณี | การจัดการ |
|---|---|
| HTTP 429, 5xx, timeout, connectivity | `until-successful` maxRetries `${ingest.maxRetries}` (เริ่ม 3), หน่วง `${ingest.retryMillis}` (เริ่ม 2000) |
| 400 / 401 / 403 / 404 (schema หรือสิทธิ์ผิด) | ไม่ retry, ล้มแหล่งนั้นทันที |
| retry หมดแล้วยังล้ม | ล้มแหล่งนั้น, log ERROR พร้อม correlationId, object, ลำดับชุด, status, reason |

เพิ่ม error type `C360:DATACLOUD_REJECTED` (ไม่ retry) กับ `C360:DATACLOUD_UNAVAILABLE` (retry) เพื่อให้ MUnit ทดสอบได้

### 3.5 Reject (เลือก ก. ไฟล์ JSONL 2026-12-09)

watermark เลื่อนผ่าน record ที่ reject ไปแล้ว ถ้าไม่บันทึกไว้ reject จะหายไป จึงต้องบันทึก **ก่อน** ส่งเข้า Data Cloud

| ตัวเลือก | ข้อดี | ข้อเสีย |
|---|---|---|
| **ก. ไฟล์ JSONL ผ่าน File connector** `rejects/rejects-yyyyMMdd.jsonl` (**เลือกแล้ว**) | ทำได้ทันที ไม่ต้องรอใคร | ไม่อยู่ใน DB ค้นด้วย SQL ไม่ได้ |
| ข. ตาราง `C360_REJECTS` ใน Oracle | ค้นและรายงานง่าย | ต้องมี user ที่เขียนได้ (`C360_READER` อ่านอย่างเดียว) |
| ค. log อย่างเดียว | ง่ายที่สุด | ค้นย้อนหลังยาก |

แต่ละแถวเก็บ: `run_id` (correlationId), `object`, `id`, `reason`, `rejected_at` (UTC)

### 3.6 Connection และ secrets

`global-config.xml` เพิ่ม `sdc:config name="DataCloud_Config"` แบบ `oauth-jwt`:

| ค่า | ที่เก็บ |
|---|---|
| consumer key ของ Connected App | `secure-poc.yaml` (เข้ารหัส) |
| keystore `.jks` และ password | ไฟล์ `.jks` อยู่นอก git (เพิ่มใน `.gitignore` และ `_muleExclude`), password ใน `secure-poc.yaml` |
| username (subject), audience URL | `config-poc.yaml` |

ก่อน commit สแกน `target/` และ git index หา key และไฟล์ `.jks` เหมือนเดิม

## 4. MUnit: `src/test/munit/datacloud-ingest-test-suite.xml`

mock `sdc:insert-objects` ทุก test ไม่ต้องมี Data Cloud จริง

| Test | ตรวจอะไร |
|---|---|
| `ingest-chunks` | 650 record, chunkSize 300 -> เรียก 3 ครั้ง (300/300/50), body เป็น `{data: [...]}`, object name ถูกต้อง |
| `ingest-off-mode` | `ingest.mode=off` ไม่เรียก `insertObjects` เลย |
| `ingest-failure-keeps-watermark` | ชุดที่ 2 ของ `sales_order` ล้ม -> `sap_watermark` ไม่เปลี่ยน |
| `ingest-sources-independent` | SAP ล้ม -> `oracle_watermark` ยังเลื่อน |
| `ingest-retry-exhausted` | 429 ทุกครั้ง -> ลอง 4 ครั้งต่อแหล่ง, `MULE:RETRY_EXHAUSTED`, ไม่เลื่อน watermark |
| `ingest-not-accepted`, `ingest-live-not-configured`, `ingest-chunk-too-large` | ล้มแบบไม่ retry ทั้งสามแบบ |
| `ingest-no-retry-on-400` | 400 -> เรียกครั้งเดียว, แหล่งนั้นล้ม |
| `rejects-persisted` | reject ถูกบันทึกก่อนส่ง และถูกบันทึกแม้การส่งล้ม |
| `canonical-full-load` (มีอยู่แล้ว) | รันกับ `ingest.mode=off`, ผลเหมือนเดิม |

### 4.1 ต่างจากแผนเดิม

- จุดเรียก Data Cloud เป็น `raise-error` ที่มี `doc:id` คงที่ (แบบเดียวกับ `sap.mode=rfc`) แทนการใส่ `sdc:insert-objects` ไว้เลย
  เพราะ `DataCloud_Config` ที่ยังไม่มี keystore อาจทำให้แอปเริ่มไม่ได้ใน Studio
- ไม่มี test "429 หนึ่งครั้งแล้วสำเร็จ": error ที่ออกจาก `then-call` flow ของ MUnit 3.7 กลายเป็น `MULE:UNKNOWN` เสมอ
  จึงจำลอง 429 ได้เฉพาะแบบ `then-return` ที่คืน error ทุกครั้ง (`ingest-retry-exhausted`) การลองใหม่แล้วสำเร็จเป็นพฤติกรรมปกติของ `until-successful`
- `rejects.dir` เป็น path เต็ม (`~/c360-poc/rejects`) และสร้างโฟลเดอร์ให้เอง เพราะ `workingDir` ของ File connector ต้องมีอยู่ก่อน
- ขนาดจริงของ full load (dry-run): ชุดใหญ่สุด `loyalty_member` 103,216 byte, `sales_order` 89,253, `customer_profile` 87,631 ต่อ 300 record

## 5. ลำดับงาน

| # | งาน | ต้องรอ |
|---|---|---|
| 1 | ~~แปลงเวลาเป็น UTC, config `ingest.*`, `clear_data`=NEVER~~ (เสร็จ) | - |
| 2 | ~~บันทึก reject เป็นไฟล์ JSONL (ข้อ 3.5)~~ (เสร็จ) | - |
| 3 | ~~`datacloud-ingest.xml` + `ingest.mode=off` + ย้ายจุดบันทึก watermark~~ (เสร็จ) | - |
| 4 | ~~`error-handling.xml` + error types~~ (เสร็จ) | - |
| 5 | ~~MUnit ชุดทดสอบ Data Cloud (ข้อ 4)~~ (เสร็จ 10 test) | - |
| 6 | `DataCloud_Config` แบบ `oauth-jwt` + secrets แล้วแทน `raise-error doc:id="dc-insert-objects"` ใน `error-handling.xml` ด้วย `sdc:insert-objects` (คง `doc:id` เดิม MUnit จึงใช้ต่อได้) | Salesforce admin: Connected App |
| 7 | ส่งจริงครั้งแรก (ข้อ 6) | consultant: connector `SAP_Oracle_C360` + Data Stream 3 ตัว |
| 8 | ~~README~~ (เสร็จ), `datacloud/README.md`, หน้า pipeline, plan doc | - |

ข้อ 2-5 ไม่ต้องรอใคร

## 6. การทดสอบรับงาน (เมื่อมี Data Cloud จริง)

1. รีเซ็ต watermark (Clear Application Data = Always หนึ่งครั้ง แล้วกลับเป็น Never)
2. `ingest.mode=live` รันหนึ่งรอบ log ต้องเป็น sent customer_profile=494 loyalty_member=440 sales_order=3000 และ reject 6
3. รอการประมวลผล (3-15 นาที) แล้วนับใน Data Cloud ด้วย `queryAnsiSqlV2` หรือหน้า Data Stream: ต้องได้ 494 / 440 / 3,000
4. ตรวจหนึ่ง record ต่อ object (สมชาย `SAP-0000104523`, `LOY-88017`, order `0000041187`): ค่าเวลาเป็น UTC ถูกต้อง, field ที่ส่ง `null` ไม่ทำให้ error
5. รีเซ็ตแล้วรันซ้ำ: จำนวนใน Data Cloud ต้องไม่เพิ่ม (ยืนยัน upsert ทั้ง 3 stream)
6. แก้ข้อมูลหนึ่งแถวใน oracle-sim แล้วรอรอบถัดไป: Data Cloud ได้ค่าใหม่, ส่งเฉพาะแถวที่เปลี่ยน

## 7. เรื่องที่ยังเปิดอยู่

| เรื่อง | สถานะ | หมายเหตุ |
|---|---|---|
| `sales_order` (Engagement) upsert ด้วย `order_id` | รอ consultant | ถ้าไม่ได้ ถาม consultant ว่าควรใช้ category อื่น (เช่น Other) แทนได้หรือไม่ การทดสอบข้อ 6.5 ขึ้นกับเรื่องนี้ |
| `order_datetime` เป็น 17:00Z ของวันก่อนหน้า | ให้ consultant ยืนยัน | ถูกต้องในแง่เวลาจริง แต่รายงานที่ตัดวันตาม UTC จะเห็น order เร็วขึ้นหนึ่งวัน |
| `last_modified` เป็น null ได้ | ยังไม่ตัดสิน | ถ้าเวลาจากต้นทางแปลงไม่ได้ `toUtc` คืน null และ record ยังถูกส่ง ตัวเลือก: reject `invalid last_modified` |
| สำเนาเก่าที่ยังเป็น `+07:00` | ต้องอัปเดต | `index.html`, หน้า pipeline ที่ publish, plan doc และ `datacloud/README.md` ถ้าส่งให้ consultant ไปแล้ว (schema field ไม่เปลี่ยน ไม่ต้องอัปโหลดใหม่) |
| Connected App (JWT) | รอ Salesforce admin | ระหว่างนี้ใช้ `ingest.mode=off` |
| Data Cloud รับ `null` แบบ streaming ได้หรือไม่ | ทดสอบตอนส่งจริง | ทางสำรอง: ตัด key ที่เป็น null ก่อนส่ง |
| ส่ง `sales_order_item` ด้วยหรือไม่ | ยังไม่ตัดสิน | เสนอให้ไม่รวมใน POC |
| GBSTK -> status | รอคนที่รู้ SAP | ไม่ขวางงาน |
| ไม่มี test "429 แล้วสำเร็จ" | ข้อจำกัดของ MUnit (ข้อ 4.1) | ตรวจด้วยมือตอนส่งจริงถ้าเจอ 429 |
| reject ซ้ำในไฟล์ | รู้แล้ว | ถ้าแหล่งหนึ่งล้มหลายรอบ record ชุดเดิมถูกอ่านซ้ำ reject เดิมจึงถูกต่อท้ายซ้ำทุกรอบ ใช้ `run_id` แยก |
| เปลี่ยน `off` เป็น `live` | ต้องรีเซ็ต watermark | โหมด `off` เลื่อน watermark ไปแล้ว |
| Bulk สำหรับ reload ทั้งหมด | ไม่ทำใน POC | streaming 14 ชุดพอสำหรับข้อมูล POC |

## อ้างอิง

- [Get Started with Ingestion API](https://developer.salesforce.com/docs/data/data-cloud-ref/guide/c360a-api-get-started.html) (limits, รูปแบบ DateTime)
- [Get Started with Ingestion API (v242)](https://developer.salesforce.com/docs/atlas.en-us.242.0.c360a_api.meta/c360a_api/c360a_api_get_started.htm) (200 KB ต่อ request, 250 request/วินาที)
- [Streaming Ingestion](https://developer.salesforce.com/docs/data/data-cloud-ref/guide/c360a-api-streaming-ingestion.htm)
- [Requirements for Ingestion API Schema File](https://developer.salesforce.com/docs/data/data-cloud-int/guide/c360-a-ingestion-api-schema-req.html)
