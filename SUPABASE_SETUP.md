# ตั้งค่า Supabase สำหรับ MetungShop

คู่มือนี้สร้างโปรเจกต์ Supabase ด้วยตนเอง (แอปไม่ได้สร้างโปรเจกต์คลาวด์ให้) ใช้คีย์แบบ publishable/anon ในเว็บเท่านั้น ห้ามนำ `service_role` ไปใส่ในไฟล์ `.env` หรือโค้ดหน้าเว็บ

## 1. สร้างโปรเจกต์

1. เข้า [supabase.com](https://supabase.com) และสร้างโปรเจกต์ใหม่ ตั้งชื่อและรหัสผ่านฐานข้อมูล แล้วเลือก region ที่ใกล้ผู้ใช้
2. รอให้สถานะโปรเจกต์พร้อม จากนั้นเปิด **Project Settings → API**
3. คัดลอก **Project URL** และ **anon/public key** (หรือ publishable key ถ้าโปรเจกต์แสดงแบบใหม่)

## 2. สร้างตารางและสิทธิ์

1. เปิดเมนู **SQL Editor → New query**
2. เปิดไฟล์ `supabase/schema.sql` ในโปรเจกต์นี้ คัดลอกทั้งหมดไปวาง แล้วกด **Run**
3. สคริปต์สร้างตาราง, RPC บันทึก/ยกเลิกการขาย, RLS และ bucket รูปส่วนตัว พร้อม policy แยกไฟล์ตาม UUID ผู้ใช้

## 3. ตั้งค่า Auth ให้สมัครด้วยชื่อผู้ใช้

แอปแปลงชื่อผู้ใช้เป็นอีเมลภายในรูปแบบ `ชื่อผู้ใช้ที่แปลงเป็นตัวพิมพ์เล็ก@metungshop.local` โดยไม่ส่งอีเมลจริง จึงต้องปิดการยืนยันอีเมล:

1. ไปที่ **Authentication → Providers → Email**
2. ปิด **Confirm email** แล้วบันทึก
3. ตั้ง password policy ขั้นต่ำ 8 ตัวอักษร (แอปตรวจซ้ำอีกชั้น)

ชื่อผู้ใช้ถูกเก็บแบบตัวพิมพ์เล็กและมี unique constraint แบบ case-insensitive ผ่านการ normalize ในแอปและ `profiles.username`. Supabase Auth ไม่มีการส่งอีเมลรีเซ็ตให้บัญชีเหล่านี้; ผู้ดูแลต้องรีเซ็ตผู้ใช้จากแดชบอร์ด Supabase Auth.

## 4. เชื่อมแอป

```sh
cp .env.example .env
```

แก้ `.env`:

```env
VITE_SUPABASE_URL=https://YOUR_PROJECT.supabase.co
VITE_SUPABASE_ANON_KEY=YOUR_ANON_OR_PUBLISHABLE_KEY
```

ติดตั้ง dependencies แล้วเริ่มแอป:

```sh
npm install
npm run dev
```

อย่า commit `.env`. `.env.example` มีเพียงค่าตัวอย่างสำหรับคีย์ public เท่านั้น

## 5. เปิดใช้งาน

สมัครบัญชีจากหน้าแอป หนึ่งบัญชีแทนหนึ่งร้าน ข้อมูลแต่ละร้านแยกด้วย RLS ตาม `auth.uid()`. รูปสินค้าและ QR อยู่ใน private bucket และเข้าถึงตามโฟลเดอร์ UUID ของบัญชี ผู้ใช้หนึ่งคนจึงไม่อ่านข้อมูลของอีกคนได้

สำหรับติดตั้งบนมือถือ ให้เปิด URL ผ่าน HTTPS แล้วใช้คำสั่งติดตั้งของเบราว์เซอร์ Android/Chrome หรือบน iPhone ใช้ Safari → แชร์ → เพิ่มไปยังหน้าจอโฮม. ก่อนนำไปใช้จริง ให้ทดสอบ signup, sale, cancel และการอัปโหลดภาพบนโปรเจกต์ของตนเอง.
