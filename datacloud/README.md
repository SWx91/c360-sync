# Data Cloud: Ingestion API สำหรับ c360-sync

ส่งไฟล์นี้และ `c360-schema.yaml` ให้ Data Cloud consultant

## 1. Ingestion API connector

Data Cloud Setup > Ingestion API > New
- Connector name: `SAP_Oracle_C360` (c360-sync ใช้ชื่อนี้เป็น `ingest.sourceName`)
- Upload Files: `c360-schema.yaml` ได้ 3 object: `customer_profile`, `loyalty_member`, `sales_order`

## 2. Data Stream (หนึ่ง stream ต่อ object)

| Object | Category | Primary key | Event time | Record modified |
|---|---|---|---|---|
| `customer_profile` | Profile | `customer_id` | - | `last_modified` |
| `loyalty_member` | Profile | `member_id` | - | `last_modified` |
| `sales_order` | Engagement | `order_id` | `order_datetime` | `last_modified` |

c360-sync ส่งซ้ำได้: watermark ใช้ `>=` และการรีเซ็ต watermark จะส่งข้อมูลเดิมทั้งชุด
ทุก stream ต้อง upsert ด้วย primary key ข้างบน **ช่วยยืนยันว่า `sales_order` ที่เป็น Engagement upsert ด้วย `order_id` ได้**
ไม่เช่นนั้นการทดสอบ "รันซ้ำไม่สร้างข้อมูลซ้ำ" จะไม่ผ่าน

## 3. Mapping ไป DMO สำหรับ Identity Resolution (ข้อเสนอ)

| Field | `customer_profile` | `loyalty_member` |
|---|---|---|
| Individual Id | `customer_id` | `member_id` |
| First / Last Name | `first_name` / `last_name` | `first_name` / `last_name` |
| Contact Point Email | `email` | `email` |
| Contact Point Phone | `phone` (E.164) | `phone` (E.164) |
| Party Identification (SAP customer no.) | `sap_customer_no` | `sap_customer_no` |

`sap_customer_no` ทั้งสอง object เป็น 10 หลักมี 0 นำหน้าแล้ว จับคู่ตรงตัวได้ (match rule ข้อ 1)
`sales_order.customer_id` ชี้ไปที่ `customer_profile.customer_id`

## 4. รูปแบบข้อมูล

- `date`: `yyyy-MM-dd` เช่น `2021-03-15`
- `date-time`: ISO 8601 UTC Zulu `yyyy-MM-dd'T'HH:mm:ss.SSS'Z'` ตามที่ Ingestion API กำหนด เช่น `2026-12-04T03:15:00.000Z` (= 10:15 เวลาไทย)
- `sales_order.order_datetime` คือ 00:00 เวลาไทยของ `AUDAT` จึงเป็น 17:00Z ของวันก่อนหน้า เช่น AUDAT `20261128` -> `2026-11-27T17:00:00.000Z`
- ค่าที่ไม่มีหรือใช้ไม่ได้ (อีเมลหรือเบอร์ผิดรูปแบบ) ส่งเป็น null
- record ที่ไม่มีทั้งอีเมลและเบอร์ หรือข้อมูลบังคับผิด ไม่ถูกส่ง ไปอยู่ใน reject ของ c360-sync แทน
- `sales_order.status` ยังเป็นค่าชั่วคราว (A = OPEN, B = IN_PROCESS, C = DELIVERED) ค่าดิบอยู่ใน `status_code`

## ข้อมูลชุด POC

| Object | Record (initial load) |
|---|---|
| `customer_profile` | 494 (reject 6 ราย TC-05) |
| `loyalty_member` | 440 |
| `sales_order` | 3,000 |
