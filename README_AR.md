# توثيق تنفيذ الطلب الأول: أوراكل

## بيئة العمل وطريقة التنفيذ

- القاعدة: **Oracle Database 11g Enterprise Edition 11.2.0.4** (النسخة المطلوبة؛ نسخة XE لا تدعم Partitioning).
- الحاوية: `oracle11g-ee`. الاتصال من SQL Developer: المضيف `127.0.0.1`، المنفذ `1523`، Service name `EE.oracle.docker`. ومن داخل الحاوية: `//localhost:1521/EE.oracle.docker`.
- صورة Docker المستخدمة (صورة غير رسمية، كلمة مرور SYSTEM الافتراضية `oracle`):
  `docker run -d --name oracle11g-ee -p 127.0.0.1:1523:1521 -e WEB_CONSOLE=false -v oracle11g-ee-data:/u01/app/oracle babim/oracledatabase:11.2.0.4`
- تنبيه: في أول تشغيل قد يتوقف DBCA عند `76%` (خطوة `catbundleapply`) دون أن يُنشئ ملف `spfile`. القاعدة نفسها تكون مكتملة. الحل: `shutdown immediate` ثم إيقاف DBCA، ثم بعد إعادة تشغيل الحاوية: `CREATE SPFILE FROM PFILE='/u01/app/oracle/admin/EE/pfile/init.ora'; STARTUP;` وتشغيل `@?/rdbms/admin/utlrp.sql`.
- ترتيب التشغيل في SQL Developer، كل ملف بـ **Run Script (F5)**:
  1. `admin_setup.sql` على اتصال SYSTEM. استبدل قبله عبارتي كلمة المرور النائبتين بكلمتي مرور من اختيارك.
  2. `homework_schema.sql` ثم `homework_tests.sql` على اتصال `HOMEWORKU`.
  3. `verify.sql` على اتصال SYSTEM، وخذ صورة شاشة لكل نتيجة (البنود 1 و3 و4 و5 و6 و7).
  4. أمر `expdp` من `backup_instructions.txt` (البند 8) **في آخر المشروع**، بعد المحور الثاني.
- القاعدة تعمل في وضع `NOARCHIVELOG` (الوضع الافتراضي الذي أنشأها به DBCA).

## تنفيذ البنود التسعة

1. أُنشئت مساحة `HOMEWORKTS` من ثلاثة ملفات بيانات: `homework01.dbf` بحجم 400 MB و`homework02.dbf` و`homework03.dbf` بحجم 300 MB لكل منهما. المجموع الابتدائي 1000 MB. تتمدد الملفات تلقائيًا بخطوات 10 MB، وحدودها القصوى 800 و600 و600 MB؛ أي 2000 MB إجمالًا.
2. عند الحاجة إلى توسعة المساحة يمكن تكبير ملف موجود مع المحافظة على سقف إجمالي قدره 2000 MB. مثال: `ALTER DATABASE DATAFILE '/u01/app/oracle/oradata/EE/homework01.dbf' RESIZE 500M`. ويمكن إضافة ملف جديد بشرط توزيع حدود التمدد بحيث لا يتجاوز مجموع الحدود القصوى للملفات 2000 MB. يلزم توفر مساحة على القرص.
3. أول استعلام في `verify.sql` يعرض **كل** مساحات التخزين، الدائمة والمؤقتة (`DBA_DATA_FILES` مع `DBA_TEMP_FILES` بـ `UNION ALL`). لكل مساحة يعرض حجمها الإجمالي (`SUM ... OVER (PARTITION BY ...)`)، والمسار الفيزيائي لكل ملف من ملفاتها وحجمه.
4. أُنشئ `HOMEWORKPF`: تغيير كلمة المرور كل 30 يومًا، مهلة سماح يوم واحد، قفل بعد 3 محاولات دخول فاشلة لمدة يوم، الخمول 15 دقيقة، وجلستان كحد أقصى لكل مستخدم. تم تفعيل `RESOURCE_LIMIT=TRUE` كي تُفرض حدود الموارد.
5. أُنشئ المستخدم `HOMEWORKU` بمساحة افتراضية `HOMEWORKTS` وحصة 100 MB، وصلاحيتي `CREATE SESSION` و`CREATE TABLE` مباشرة فقط.
6. أُنشئ الجدول `ROLE_DEMO` في حساب آخر هو `HW_OWNER`. ثم أُنشئ الدور `HOMEWORK_ROLE` ومُنح:
   - `CREATE SESSION` للاتصال.
   - `CREATE ANY INDEX` لإنشاء الفهارس. لا توجد في أوراكل صلاحية نظام اسمها `CREATE INDEX`: الفهرس على جدولك لا يحتاج صلاحية إضافية، والفهرس على جدول حساب آخر يحتاج `CREATE ANY INDEX`. أما صلاحية الكائن `INDEX ON table` فلا تعمل إذا جاءت عن طريق دور، وقد جرّبنا ذلك فأعطت `ORA-01031`.
   - `SELECT, INSERT, UPDATE, DELETE` على `HW_OWNER.ROLE_DEMO`.

   ثم أُسند الدور إلى `HOMEWORKU`. اختبارات `homework_tests.sql` تقرأ الجدول، وتضيف صفاً وتعدّله وتحذفه ثم تتراجع بـ `ROLLBACK`. ثم تنشئ فهرساً على الجدول وتحذفه، وتعرض `SESSION_PRIVS` و`SESSION_ROLES` لإثبات الصلاحيات الفعلية.
7. في آخر `verify.sql`: استعلام حالة ملفات redo، ثم `ALTER SYSTEM SWITCH LOGFILE`، ثم الاستعلام نفسه مرة ثانية. يظهر في النتيجة أن المجموعة التي كانت `CURRENT` أصبحت `ACTIVE`، وأن المجموعة التالية أصبحت `CURRENT` برقم `SEQUENCE#` أكبر. في وضع `NOARCHIVELOG` يبقى عمود `ARCHIVED` بقيمة `NO`، والتبديل نفسه يعمل عادياً.
8. التعليمة:
   `expdp SYSTEM SCHEMAS=HOMEWORKU CONTENT=METADATA_ONLY DIRECTORY=DATA_PUMP_DIR DUMPFILE=homeworku_metadata.dmp LOGFILE=homeworku_metadata.log REUSE_DUMPFILES=Y`

   تأخذ تعريفات كل كائنات الحساب دون أي صف من البيانات. الخطوات وشرح كل خيار في `backup_instructions.txt`. تُؤخذ النسخة في آخر المشروع، ويُرفق ملف `homeworku_metadata.log` بالتقرير. الدليل على أنها دون بيانات: السجل لا يحوي أي سطر `. . exported ... rows`.
9. أُنشئ مخطط نظام إدارة بنك وفق الرسم في `homework_schema.sql`: BRANCH, EMPLOYEE, CUSTOMER, ACCOUNT, CUSTOMER_ACCOUNT, CARD, LOAN, LOAN_PAYMENT, EXTERNAL_CUSTOMER, BANK_TRANSACTION. يتضمن مفاتيح أساسية وخارجية وقيود تحقق وبيانات اصطناعية تغطي أنواع الحركات `WITHDRAWAL`, `TRANSFER`, `DEPOSIT`.

## إجابات الأسئلة النظرية

- **توسيع tablespace ممتلئ:** إضافة datafile أو تكبير ملف موجود. يحدد `MAXSIZE` سقف التمدد الآلي ويجب توفر مساحة على القرص.
- **Tablespace وDataFile:** الـtablespace حاوية منطقية للتخزين، أما datafile فهو ملف نظام تشغيل يخزن البيانات الفعلية لذلك الـtablespace. يمكن أن يضم tablespace عدة ملفات بيانات.
- **Profile:** مجموعة حدود للتحقق من كلمات المرور واستهلاك الموارد، تُربط بمستخدم وتطبق عليه. لا تُفرض حدود الموارد حتى تفعيل `RESOURCE_LIMIT`.
- **Role:** مجموعة صلاحيات يمكن منحها لمستخدم بدل تكرار المنح مباشرة. صلاحيات الكائن مثل SELECT على جدول معين يمنحها مالك الجدول.
- **Redo log switch:** يغلق Oracle مجموعة redo الحالية وينتقل إلى التالية. تساعد redo logs في الاستعادة بعد الأعطال؛ تعرض `V$LOG` و`V$LOGFILE` رقم المجموعة وتسلسلها وحالتها وأعضاءها.
- **نسخة metadata_only:** تحفظ تعريفات الكائنات وDDL دون صفوف البيانات. ملف dump وسجل التصدير ناتجان منفصلان.
- **حدود المفاتيح الخارجية:** المفتاح الخارجي يضمن وجود الطرف المشار إليه، لكنه لا يفرض وحده حدًا أدنى من صفوف الأبناء؛ مثل وجوب وجود حركة لكل حساب أو وجود حساب لكل عميل. يحتاج ذلك إلى منطق إضافي مثل trigger مؤجل أو إجراء تطبيقي.

## ملاحظة على بيانات البطاقات

حقل `CVV_CODE` موجود وفق الرسم، لكنه اختياري في المخطط، ولا تحوي بيانات الاختبار قيمة له. البيانات كلها اصطناعية، ولا يُحفظ أي CVV حقيقي.







