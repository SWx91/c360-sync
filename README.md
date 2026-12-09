# c360-sync

Mule app ของ POC Customer 360: อ่าน SAP จำลอง (schema `SAPSIM`) และ Oracle loyalty (schema `LOYALTY`) จาก container `oracle-sim`
แล้วส่งเข้า Data Cloud (สัปดาห์ 2)

## โครงสร้าง

| ไฟล์ | เนื้อหา |
|---|---|
| `src/main/mule/global-config.xml` | properties, Secure Properties, `SapSim_Config`, `Oracle_Config`, `watermarkStore` |
| `src/main/mule/c360-sync.xml` | `c360-sync-flow`: scheduler → watermark → scatter-gather (SAP, Oracle) → log → เก็บ watermark |
| `src/main/mule/sap-adapter.xml` | `sap-get-customers`, `sap-get-orders`, `sap-get-server-time` เลือกแหล่งตาม `sap.mode` |
| `src/main/mule/sap-rfc.xml` | โครงโหมด `rfc` (BAPI ผ่าน SAP Connector) ดูหัวข้อโหมด rfc |
| `src/main/mule/sap-extract.xml` | เรียก adapter แล้วรวมเป็น `{ customers, orders, watermark }` |
| `src/main/mule/oracle-extract.xml` | สมาชิก + คะแนน (LEFT JOIN) ที่เปลี่ยนตั้งแต่ watermark → `{ members, watermark }` |
| `src/main/mule/error-handling.xml` | ยังว่าง (สัปดาห์ 3) |
| `src/main/resources/dwl/canonical.dwl` | แปลงเป็น `customers`, `loyalty_members`, `sales_orders` และแยก `rejects` (object, id, reason) |
| `src/main/resources/dwl/Normalize.dwl` | ฟังก์ชัน `normEmail`, `normPhone` (E.164), `pad10`, `sapDate`, `sapDateTime`, `toUtc` (UTC Zulu สำหรับ Data Cloud), `toNumber` |
| `src/main/resources/dwl/bapi-customers.dwl`, `bapi-orders.dwl` | แปลงผล BAPI (XML) เป็นสัญญาเดียวกับโหมด sim |
| `src/main/resources/dwl/sapsim-to-bapi.dwl` | จัดแถว SAPSIM เป็นโครงที่ adapter คืน คงชื่อ field SAP, รวม VBAP เป็น `ITEMS`, trim `WAERK` |
| `src/main/resources/config-poc.yaml` | DB, `sap.mode`, schedule, watermark, `orderStatus` (GBSTK → สถานะ ชั่วคราว) |
| `src/main/resources/secure-poc.yaml` | รหัสผ่าน DB ที่เข้ารหัสแล้ว (AES/CBC) |
| `.secure-key` | key สำหรับถอดรหัส (gitignored ห้าม commit ห้ามใส่ใน jar) |
| `_muleExclude` | ไฟล์ที่ไม่ให้ใส่ใน jar (`*.launch`, `.secure-key`) |
| `src/test/munit/canonical-test-suite.xml`, `sap-rfc-test-suite.xml` | MUnit 5 test (ดูหัวข้อทดสอบ) |
| `tools/encrypt-property.sh` | เข้ารหัสค่าใหม่สำหรับ `secure-poc.yaml` |

## เปิดใน Anypoint Studio

1. File > Import > Anypoint Studio > **Anypoint Studio project from File System**
2. Project Root: `.../POC/c360-sync` และ **ไม่ติ๊ก** Copy project into workspace
3. Finish (รอ Studio โหลด dependency จาก `pom.xml`)

## รัน

1. `oracle-sim` ต้อง healthy: `cd ../oracle-sim && docker compose ps`
2. Run > Run Configurations > Mule Applications > **c360-sync-poc** > Run
   ตั้งค่าไว้แล้วในไฟล์ `c360-sync-poc.launch` (gitignored เพราะมี key) ได้แก่ VM argument `-M-Dsecure.key=...`
   และ Clear Application Data = **Never** (ไม่เช่นนั้น watermark หาย)
   ถ้าเปลี่ยน key ต้องแก้ค่าใน launch นี้ด้วย
3. ภายใน 1 นาที Console ต้องขึ้น

```
[<correlationId>] start sap_watermark=1900-01-01T00:00:00.000+07:00 oracle_watermark=...
[<correlationId>] read customers=500 orders=3000 order_items=5932 members=440
[<correlationId>] canonical customer_profile=494 loyalty_member=440 sales_order=3000 rejects=6 {"customer_profile": 6}
[<correlationId>] done in ... ms, new sap_watermark=... oracle_watermark=...
```

รอบถัดไป (ทุก `schedule.frequency` นาที) จะได้เฉพาะ record ที่เปลี่ยน ถ้าไม่มีอะไรเปลี่ยนได้ 0 ทั้งหมด

## กฎของ canonical.dwl

| กฎ | ผลเมื่อไม่ผ่าน |
|---|---|
| อีเมล: trim, ตัวเล็ก, ต้องมีรูปแบบ `x@y.z` | อีเมลเป็น null |
| เบอร์: แปลงเป็น E.164 (`0…` → `+66…`) และต้องผ่าน `^\+[1-9][0-9]{7,14}$` | เบอร์เป็น null |
| ลูกค้าและสมาชิกต้องมีอีเมลหรือเบอร์ที่ใช้ได้ (TC-05) | reject `no valid email or phone` |
| สมาชิกต้องมีแถวคะแนน และคะแนนต้องไม่ติดลบ | reject `no points record` / `negative points balance` |
| order ต้องมีวันที่ถูกต้อง และยอดเงินต้องไม่ว่างและไม่ติดลบ | reject `invalid order date` / `missing amount` / `negative amount` |
| `GBSTK` → `status` ตาม `orderStatus` ใน config, รหัสที่ไม่รู้จัก → `UNKNOWN` (ค่าดิบอยู่ใน `status_code`) | ไม่ reject |

`last_modified` มาจากเวลาในระบบต้นทาง (`LAST_CHANGED` / `LAST_UPDATED`) ไม่ใช่ `now()`

## Watermark

- เก็บใน Object Store `watermarkStore` แยก key `sap_watermark` และ `oracle_watermark`
- ค่าคือเวลาของ DB ต้นทาง (`SYSTIMESTAMP`) ตอนเริ่มอ่าน ไม่ใช่เวลาของเครื่อง Mule จึงไม่มีปัญหานาฬิกาไม่ตรงกัน
- query ใช้ `>=` ดังนั้น record ที่เปลี่ยนตรงขอบเวลาอาจถูกอ่านซ้ำ ปลายทางต้อง upsert
- สัปดาห์ 1 เก็บ watermark หลังอ่านสำเร็จ สัปดาห์ 2 จะย้ายไปเก็บหลังส่งเข้า Data Cloud สำเร็จ
- รีเซ็ต (initial load ใหม่): Run Configurations > `c360-sync-poc` > General > Clear Application Data = **Always** รันหนึ่งครั้ง แล้วตั้งกลับเป็น **Never**
- ข้อจำกัดของ SAPSIM: `ADR6` ไม่มีคอลัมน์เวลา แก้อีเมลอย่างเดียวจะไม่ถูกอ่าน ต้องแตะ `KNA1.LAST_CHANGED` ด้วย

## ทดสอบ (MUnit)

MUnit มี 2 suite รวม 5 test

| Test | ตรวจอะไร | ต้องใช้ DB |
|---|---|---|
| `normalize-functions` | อีเมล, เบอร์ E.164, `pad10`, วันที่ SAP | ไม่ |
| `canonical-edge-cases` | กฎ reject, สถานะ `UNKNOWN`, ค่า default | ไม่ |
| `canonical-full-load` | รัน `c360-sync-flow` จริง: 494/440/3000 reject 6, ค่าของสมชาย, รอบที่ 2 ได้ว่าง | ใช่ (oracle-sim ต้องรัน) |
| `rfc-mode-same-canonical-as-sim` | mock BAPI 3 ตัว: adapter คืน field ชุดเดียวกับ sim และ canonical ของสมชาย/order 0000041187 ตรงกับโหมด sim | ไม่ |
| `rfc-mode-not-configured` | ไม่มี SAP Connector: error `C360:SAP_RFC_NOT_CONFIGURED` | ไม่ |

- Studio: คลิกขวาที่ suite > Run MUnit suite ครั้งแรกจะล้ม เพราะยังไม่มี key
  ให้เปิด Run Configurations > MUnit > `canonical-test-suite` > Arguments > VM arguments ใส่ `-Dsecure.key=<ค่าใน .secure-key>` แล้วรันใหม่
- Maven: `mvn test -Dsecure.key="$(cat .secure-key)"` ต้องได้ทุก suite `Failed: 0` (3 + 2 test)

ปิด surefire report ไว้ใน `pom.xml` เพราะ report บันทึก system property ซึ่งรวมถึง key
และ `_muleExclude` กันไม่ให้ `*.launch` กับ `.secure-key` ถูกคัดลอกเข้า jar

## โหมด rfc (โครง สำหรับ SAP spike)

`sap.mode: "rfc"` เรียก `sap-rfc.xml`:
1. `BAPI_CUSTOMER_GETLIST` เอา KUNNR ทั้งหมด
2. ต่อลูกค้า (parallel 4): `BAPI_CUSTOMER_GETDETAIL2` และ `BAPI_SALESORDER_GETLIST` (`sap.salesOrg` ค่าสมมติ `1000`)
3. `dwl/bapi-customers.dwl` และ `dwl/bapi-orders.dwl` แปลงเป็นโครงเดียวกับโหมด sim ส่วนหลังจากนั้นไม่ต้องแก้

ตอนนี้ทุกจุดเรียก RFC เป็น `raise-error` ที่มี `doc:id` คงที่ (`rfc-customer-getlist`, `rfc-customer-getdetail2`, `rfc-salesorder-getlist`)
ซึ่ง MUnit mock แทนได้ เมื่อได้ SAP จริงให้:
1. เพิ่ม dependency SAP Connector และ `sapjco3.jar`, `sapidoc3.jar`, native library ที่ตรง OS
2. เพิ่ม `SAP_Config` ใน `global-config.xml` (host, system number, client, RFC user)
3. แทนแต่ละ `raise-error` ด้วย `<sap:sync-rfc key="BAPI_..." doc:id="(คงเดิม)">` โดย request XML จัดไว้ใน payload แล้ว
4. ตรวจชื่อ field ของ BAPI กับระบบจริง แก้เฉพาะ `dwl/bapi-*.dwl` แล้วรัน MUnit ให้ผ่านทั้งสองโหมด

ข้อจำกัดที่ต้องตัดสินใจใน spike:
- BAPI มาตรฐานไม่มีเวลาที่แก้ไข: โหมด rfc อ่านทั้งหมดทุกรอบ และ `last_modified` = เวลาเริ่มรอบ
  ทางเลือก: IDoc `DEBMAS`/`ORDERS05` หรือ Z-RFC ที่อ่าน `CDHDR` / `VBAK-AEDAT`
- 500 ลูกค้า = 1,001 RFC ต่อรอบ (ทุก 15 นาที) ต้องคุยกับทีม SAP เรื่องภาระ
- `DOC_STATUS` ของ `BAPI_SALESORDER_GETLIST` อาจไม่ใช่รหัส A/B/C ถ้าไม่ตรง `status` จะเป็น `UNKNOWN`

## เข้ารหัสค่าใหม่

```bash
tools/encrypt-property.sh "$(cat .secure-key)" "<ค่า>"
```

ได้ `![...]` ไปวางใน `secure-poc.yaml` แล้วอ้างใน XML ด้วย `${secure::<ชื่อ>}`
ถ้าเปลี่ยน key ต้องเข้ารหัสทุกค่าใหม่

## Error ที่พบบ่อย

| ข้อความ | สาเหตุ |
|---|---|
| `ORA-12541` / Connection refused | container ไม่ได้รัน → `docker compose up -d` |
| `ORA-01017` | รหัสผ่านไม่ตรงกับ `C360_READER_PASSWORD` ใน `oracle-sim/.env` → เข้ารหัสใหม่ |
| `ORA-12514` | service name ต้องเป็น `FREEPDB1` |
| `ORA-00942` | user ต้องเป็น `C360_READER` (มี synonym) |
| `Couldn't find configuration property value for key ${secure.key}` | ไม่ได้ใส่ VM argument |
| `Given final block not properly padded` | key ไม่ตรงกับที่ใช้เข้ารหัส |
