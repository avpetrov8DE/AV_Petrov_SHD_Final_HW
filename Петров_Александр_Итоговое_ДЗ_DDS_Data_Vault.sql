-- Итоговое домашнее задание. Слой DDS по методологии Data Vault для TPC-H tiny.
-- Trino читает данные из tpch.tiny и записывает их в PostgreSQL.
-- Параметр DBeaver load_day задаёт полную загрузку (ALL) или дату заказа (ГГГГ-ММ-ДД).
@set load_day = ALL

-- 1. Создание схем и копирование восьми таблиц из tpch.tiny в stg_tpch.
-- При повторном запуске сохраняется исходный снимок.
CREATE SCHEMA IF NOT EXISTS postgresql.stg_tpch;
CREATE SCHEMA IF NOT EXISTS postgresql.dds;

CREATE TABLE IF NOT EXISTS postgresql.stg_tpch.region AS SELECT * FROM tpch.tiny.region;

CREATE TABLE IF NOT EXISTS postgresql.stg_tpch.nation AS SELECT * FROM tpch.tiny.nation;

CREATE TABLE IF NOT EXISTS postgresql.stg_tpch.customer AS SELECT * FROM tpch.tiny.customer;

CREATE TABLE IF NOT EXISTS postgresql.stg_tpch.supplier AS SELECT * FROM tpch.tiny.supplier;

CREATE TABLE IF NOT EXISTS postgresql.stg_tpch.part AS SELECT * FROM tpch.tiny.part;

CREATE TABLE IF NOT EXISTS postgresql.stg_tpch.orders AS SELECT * FROM tpch.tiny.orders;

CREATE TABLE IF NOT EXISTS postgresql.stg_tpch.partsupp AS SELECT * FROM tpch.tiny.partsupp;

CREATE TABLE IF NOT EXISTS postgresql.stg_tpch.lineitem AS SELECT * FROM tpch.tiny.lineitem;

-- 2. Модель данных. Хабы хранят бизнес-ключи, линки связывают сущности.
-- Ключи хабов и линков вычисляются по SHA-256 из имени и значений ключевых полей.
-- Пару товара и поставщика в PARTSUPP определяют partkey и suppkey.
-- Позицию LINEITEM определяют orderkey и linenumber. В ключ линка также входят
-- partkey и suppkey. Сателлиты хранят версии атрибутов по ключу родителя
-- и времени загрузки load_ts в UTC.

CREATE TABLE IF NOT EXISTS postgresql.dds.hub_region (
    region_hk varchar,
    regionkey bigint,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.hub_nation (
    nation_hk varchar,
    nationkey bigint,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.hub_customer (
    customer_hk varchar,
    custkey bigint,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.hub_supplier (
    supplier_hk varchar,
    suppkey bigint,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.hub_part (
    part_hk varchar,
    partkey bigint,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.hub_orders (
    orders_hk varchar,
    orderkey bigint,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.link_nation_region (
    nation_region_lk varchar,
    nation_hk varchar,
    region_hk varchar,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.link_customer_nation (
    customer_nation_lk varchar,
    customer_hk varchar,
    nation_hk varchar,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.link_supplier_nation (
    supplier_nation_lk varchar,
    supplier_hk varchar,
    nation_hk varchar,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.link_orders_customer (
    orders_customer_lk varchar,
    orders_hk varchar,
    customer_hk varchar,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.link_partsupp (
    partsupp_lk varchar,
    part_hk varchar,
    supplier_hk varchar,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.link_lineitem (
    lineitem_lk varchar,
    orders_hk varchar,
    part_hk varchar,
    supplier_hk varchar,
    linenumber bigint,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.sat_region (
    region_hk varchar,
    hashdiff varchar,
    name varchar,
    comment varchar,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.sat_nation (
    nation_hk varchar,
    hashdiff varchar,
    name varchar,
    comment varchar,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.sat_customer (
    customer_hk varchar,
    hashdiff varchar,
    name varchar,
    address varchar,
    phone varchar,
    acctbal decimal(18,2),
    mktsegment varchar,
    comment varchar,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.sat_supplier (
    supplier_hk varchar,
    hashdiff varchar,
    name varchar,
    address varchar,
    phone varchar,
    acctbal decimal(18,2),
    comment varchar,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.sat_part (
    part_hk varchar,
    hashdiff varchar,
    name varchar,
    mfgr varchar,
    brand varchar,
    type varchar,
    size bigint,
    container varchar,
    retailprice decimal(18,2),
    comment varchar,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.sat_orders (
    orders_hk varchar,
    hashdiff varchar,
    orderstatus varchar,
    totalprice decimal(18,2),
    orderdate date,
    orderpriority varchar,
    clerk varchar,
    shippriority bigint,
    comment varchar,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.sat_partsupp (
    partsupp_lk varchar,
    hashdiff varchar,
    availqty bigint,
    supplycost decimal(18,2),
    comment varchar,
    load_ts timestamp(3),
    record_source varchar
);

CREATE TABLE IF NOT EXISTS postgresql.dds.sat_lineitem (
    lineitem_lk varchar,
    hashdiff varchar,
    quantity decimal(18,2),
    extendedprice decimal(18,2),
    discount decimal(18,2),
    tax decimal(18,2),
    returnflag varchar,
    linestatus varchar,
    shipdate date,
    commitdate date,
    receiptdate date,
    shipinstruct varchar,
    shipmode varchar,
    comment varchar,
    load_ts timestamp(3),
    record_source varchar
);

-- 3. Загрузка DDS. Дата заказа задаёт выборку заказов, позиций и связанных
-- справочных записей. Режим ALL включает и сущности без заказов.
-- Данные разных дней накапливаются в DDS.

-- 3.1. Хабы. Добавление новых бизнес-ключей.

INSERT INTO postgresql.dds.hub_region (
    region_hk, regionkey, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
i AS (SELECT s.* FROM postgresql.stg_tpch.lineitem s JOIN o ON s.orderkey = o.orderkey),
c AS (SELECT s.* FROM postgresql.stg_tpch.customer s JOIN o ON s.custkey = o.custkey),
v AS (SELECT s.* FROM postgresql.stg_tpch.supplier s JOIN i ON s.suppkey = i.suppkey),
n AS (SELECT nationkey FROM c UNION SELECT nationkey FROM v),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.region s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.regionkey IN (SELECT regionkey FROM postgresql.stg_tpch.nation JOIN n USING (nationkey))
),
batch AS (
    SELECT to_hex(sha256(to_utf8('region|' || CAST(s.regionkey AS varchar)))) AS region_hk,
           s.regionkey AS regionkey
    FROM src s
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.region'
FROM batch b
WHERE NOT EXISTS (SELECT 1 FROM postgresql.dds.hub_region d WHERE d.region_hk = b.region_hk);

INSERT INTO postgresql.dds.hub_nation (
    nation_hk, nationkey, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
i AS (SELECT s.* FROM postgresql.stg_tpch.lineitem s JOIN o ON s.orderkey = o.orderkey),
c AS (SELECT s.* FROM postgresql.stg_tpch.customer s JOIN o ON s.custkey = o.custkey),
v AS (SELECT s.* FROM postgresql.stg_tpch.supplier s JOIN i ON s.suppkey = i.suppkey),
n AS (SELECT nationkey FROM c UNION SELECT nationkey FROM v),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.nation s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.nationkey IN (SELECT nationkey FROM n)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('nation|' || CAST(s.nationkey AS varchar)))) AS nation_hk,
           s.nationkey AS nationkey
    FROM src s
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.nation'
FROM batch b
WHERE NOT EXISTS (SELECT 1 FROM postgresql.dds.hub_nation d WHERE d.nation_hk = b.nation_hk);

INSERT INTO postgresql.dds.hub_customer (
    customer_hk, custkey, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.customer s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.custkey IN (SELECT custkey FROM o)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('customer|' || CAST(s.custkey AS varchar)))) AS customer_hk,
           s.custkey AS custkey
    FROM src s
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.customer'
FROM batch b
WHERE NOT EXISTS (SELECT 1 FROM postgresql.dds.hub_customer d WHERE d.customer_hk = b.customer_hk);

INSERT INTO postgresql.dds.hub_supplier (
    supplier_hk, suppkey, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
i AS (SELECT s.* FROM postgresql.stg_tpch.lineitem s JOIN o ON s.orderkey = o.orderkey),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.supplier s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.suppkey IN (SELECT suppkey FROM i)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('supplier|' || CAST(s.suppkey AS varchar)))) AS supplier_hk,
           s.suppkey AS suppkey
    FROM src s
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.supplier'
FROM batch b
WHERE NOT EXISTS (SELECT 1 FROM postgresql.dds.hub_supplier d WHERE d.supplier_hk = b.supplier_hk);

INSERT INTO postgresql.dds.hub_part (
    part_hk, partkey, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
i AS (SELECT s.* FROM postgresql.stg_tpch.lineitem s JOIN o ON s.orderkey = o.orderkey),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.part s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.partkey IN (SELECT partkey FROM i)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('part|' || CAST(s.partkey AS varchar)))) AS part_hk,
           s.partkey AS partkey
    FROM src s
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.part'
FROM batch b
WHERE NOT EXISTS (SELECT 1 FROM postgresql.dds.hub_part d WHERE d.part_hk = b.part_hk);

INSERT INTO postgresql.dds.hub_orders (
    orders_hk, orderkey, load_ts, record_source
)
WITH src AS (
    SELECT s.* FROM postgresql.stg_tpch.orders s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('orders|' || CAST(s.orderkey AS varchar)))) AS orders_hk,
           s.orderkey AS orderkey
    FROM src s
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.orders'
FROM batch b
WHERE NOT EXISTS (SELECT 1 FROM postgresql.dds.hub_orders d WHERE d.orders_hk = b.orders_hk);

-- 3.2. Линки. Добавление новых связей между сущностями.

INSERT INTO postgresql.dds.link_nation_region (
    nation_region_lk, nation_hk, region_hk, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
i AS (SELECT s.* FROM postgresql.stg_tpch.lineitem s JOIN o ON s.orderkey = o.orderkey),
c AS (SELECT s.* FROM postgresql.stg_tpch.customer s JOIN o ON s.custkey = o.custkey),
v AS (SELECT s.* FROM postgresql.stg_tpch.supplier s JOIN i ON s.suppkey = i.suppkey),
n AS (SELECT nationkey FROM c UNION SELECT nationkey FROM v),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.nation s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.nationkey IN (SELECT nationkey FROM n)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('nation_region|' || CAST(s.nationkey AS varchar) || '|' || CAST(s.regionkey AS varchar)))) AS nation_region_lk,
           to_hex(sha256(to_utf8('nation|' || CAST(s.nationkey AS varchar)))) AS nation_hk,
           to_hex(sha256(to_utf8('region|' || CAST(s.regionkey AS varchar)))) AS region_hk
    FROM src s
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.nation'
FROM batch b
WHERE NOT EXISTS (SELECT 1 FROM postgresql.dds.link_nation_region d WHERE d.nation_region_lk = b.nation_region_lk);

INSERT INTO postgresql.dds.link_customer_nation (
    customer_nation_lk, customer_hk, nation_hk, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.customer s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.custkey IN (SELECT custkey FROM o)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('customer_nation|' || CAST(s.custkey AS varchar) || '|' || CAST(s.nationkey AS varchar)))) AS customer_nation_lk,
           to_hex(sha256(to_utf8('customer|' || CAST(s.custkey AS varchar)))) AS customer_hk,
           to_hex(sha256(to_utf8('nation|' || CAST(s.nationkey AS varchar)))) AS nation_hk
    FROM src s
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.customer'
FROM batch b
WHERE NOT EXISTS (SELECT 1 FROM postgresql.dds.link_customer_nation d WHERE d.customer_nation_lk = b.customer_nation_lk);

INSERT INTO postgresql.dds.link_supplier_nation (
    supplier_nation_lk, supplier_hk, nation_hk, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
i AS (SELECT s.* FROM postgresql.stg_tpch.lineitem s JOIN o ON s.orderkey = o.orderkey),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.supplier s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.suppkey IN (SELECT suppkey FROM i)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('supplier_nation|' || CAST(s.suppkey AS varchar) || '|' || CAST(s.nationkey AS varchar)))) AS supplier_nation_lk,
           to_hex(sha256(to_utf8('supplier|' || CAST(s.suppkey AS varchar)))) AS supplier_hk,
           to_hex(sha256(to_utf8('nation|' || CAST(s.nationkey AS varchar)))) AS nation_hk
    FROM src s
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.supplier'
FROM batch b
WHERE NOT EXISTS (SELECT 1 FROM postgresql.dds.link_supplier_nation d WHERE d.supplier_nation_lk = b.supplier_nation_lk);

INSERT INTO postgresql.dds.link_orders_customer (
    orders_customer_lk, orders_hk, customer_hk, load_ts, record_source
)
WITH src AS (
    SELECT s.* FROM postgresql.stg_tpch.orders s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('orders_customer|' || CAST(s.orderkey AS varchar) || '|' || CAST(s.custkey AS varchar)))) AS orders_customer_lk,
           to_hex(sha256(to_utf8('orders|' || CAST(s.orderkey AS varchar)))) AS orders_hk,
           to_hex(sha256(to_utf8('customer|' || CAST(s.custkey AS varchar)))) AS customer_hk
    FROM src s
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.orders'
FROM batch b
WHERE NOT EXISTS (SELECT 1 FROM postgresql.dds.link_orders_customer d WHERE d.orders_customer_lk = b.orders_customer_lk);

INSERT INTO postgresql.dds.link_partsupp (
    partsupp_lk, part_hk, supplier_hk, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
i AS (SELECT s.* FROM postgresql.stg_tpch.lineitem s JOIN o ON s.orderkey = o.orderkey),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.partsupp s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR CAST(s.partkey AS varchar) || '|' || CAST(s.suppkey AS varchar) IN (SELECT CAST(partkey AS varchar) || '|' || CAST(suppkey AS varchar) FROM i)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('partsupp|' || CAST(s.partkey AS varchar) || '|' || CAST(s.suppkey AS varchar)))) AS partsupp_lk,
           to_hex(sha256(to_utf8('part|' || CAST(s.partkey AS varchar)))) AS part_hk,
           to_hex(sha256(to_utf8('supplier|' || CAST(s.suppkey AS varchar)))) AS supplier_hk
    FROM src s
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.partsupp'
FROM batch b
WHERE NOT EXISTS (SELECT 1 FROM postgresql.dds.link_partsupp d WHERE d.partsupp_lk = b.partsupp_lk);

INSERT INTO postgresql.dds.link_lineitem (
    lineitem_lk, orders_hk, part_hk, supplier_hk, linenumber, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.lineitem s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.orderkey IN (SELECT orderkey FROM o)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('lineitem|' || CAST(s.orderkey AS varchar) || '|' || CAST(s.partkey AS varchar) || '|' || CAST(s.suppkey AS varchar) || '|' || CAST(s.linenumber AS varchar)))) AS lineitem_lk,
           to_hex(sha256(to_utf8('orders|' || CAST(s.orderkey AS varchar)))) AS orders_hk,
           to_hex(sha256(to_utf8('part|' || CAST(s.partkey AS varchar)))) AS part_hk,
           to_hex(sha256(to_utf8('supplier|' || CAST(s.suppkey AS varchar)))) AS supplier_hk,
           s.linenumber AS linenumber
    FROM src s
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.lineitem'
FROM batch b
WHERE NOT EXISTS (SELECT 1 FROM postgresql.dds.link_lineitem d WHERE d.lineitem_lk = b.lineitem_lk);

-- 3.3. Сателлиты. Хеш атрибутов вычисляется по упорядоченному JSON-массиву.
-- Новая версия добавляется при первой загрузке или изменении хеша последней версии.

INSERT INTO postgresql.dds.sat_region (
    region_hk, hashdiff, name, comment, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
i AS (SELECT s.* FROM postgresql.stg_tpch.lineitem s JOIN o ON s.orderkey = o.orderkey),
c AS (SELECT s.* FROM postgresql.stg_tpch.customer s JOIN o ON s.custkey = o.custkey),
v AS (SELECT s.* FROM postgresql.stg_tpch.supplier s JOIN i ON s.suppkey = i.suppkey),
n AS (SELECT nationkey FROM c UNION SELECT nationkey FROM v),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.region s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.regionkey IN (SELECT regionkey FROM postgresql.stg_tpch.nation JOIN n USING (nationkey))
),
batch AS (
    SELECT to_hex(sha256(to_utf8('region|' || CAST(s.regionkey AS varchar)))) AS region_hk,
           to_hex(sha256(to_utf8(json_format(CAST(ARRAY[
               CAST(CAST(s."name" AS varchar) AS varchar),
               CAST(CAST(s."comment" AS varchar) AS varchar)
           ] AS JSON))))) AS hashdiff,
           CAST(s."name" AS varchar) AS name,
           CAST(s."comment" AS varchar) AS comment
    FROM src s
),
history AS (
    SELECT region_hk, hashdiff, row_number() OVER (PARTITION BY region_hk ORDER BY load_ts DESC) AS rn
    FROM postgresql.dds.sat_region
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.region'
FROM batch b
LEFT JOIN history d ON d.region_hk = b.region_hk AND d.rn = 1
WHERE d.hashdiff IS DISTINCT FROM b.hashdiff;

INSERT INTO postgresql.dds.sat_nation (
    nation_hk, hashdiff, name, comment, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
i AS (SELECT s.* FROM postgresql.stg_tpch.lineitem s JOIN o ON s.orderkey = o.orderkey),
c AS (SELECT s.* FROM postgresql.stg_tpch.customer s JOIN o ON s.custkey = o.custkey),
v AS (SELECT s.* FROM postgresql.stg_tpch.supplier s JOIN i ON s.suppkey = i.suppkey),
n AS (SELECT nationkey FROM c UNION SELECT nationkey FROM v),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.nation s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.nationkey IN (SELECT nationkey FROM n)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('nation|' || CAST(s.nationkey AS varchar)))) AS nation_hk,
           to_hex(sha256(to_utf8(json_format(CAST(ARRAY[
               CAST(CAST(s."name" AS varchar) AS varchar),
               CAST(CAST(s."comment" AS varchar) AS varchar)
           ] AS JSON))))) AS hashdiff,
           CAST(s."name" AS varchar) AS name,
           CAST(s."comment" AS varchar) AS comment
    FROM src s
),
history AS (
    SELECT nation_hk, hashdiff, row_number() OVER (PARTITION BY nation_hk ORDER BY load_ts DESC) AS rn
    FROM postgresql.dds.sat_nation
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.nation'
FROM batch b
LEFT JOIN history d ON d.nation_hk = b.nation_hk AND d.rn = 1
WHERE d.hashdiff IS DISTINCT FROM b.hashdiff;

INSERT INTO postgresql.dds.sat_customer (
    customer_hk, hashdiff, name, address, phone, acctbal, mktsegment, comment, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.customer s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.custkey IN (SELECT custkey FROM o)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('customer|' || CAST(s.custkey AS varchar)))) AS customer_hk,
           to_hex(sha256(to_utf8(json_format(CAST(ARRAY[
               CAST(CAST(s."name" AS varchar) AS varchar),
               CAST(CAST(s."address" AS varchar) AS varchar),
               CAST(CAST(s."phone" AS varchar) AS varchar),
               CAST(CAST(s."acctbal" AS decimal(18,2)) AS varchar),
               CAST(CAST(s."mktsegment" AS varchar) AS varchar),
               CAST(CAST(s."comment" AS varchar) AS varchar)
           ] AS JSON))))) AS hashdiff,
           CAST(s."name" AS varchar) AS name,
           CAST(s."address" AS varchar) AS address,
           CAST(s."phone" AS varchar) AS phone,
           CAST(s."acctbal" AS decimal(18,2)) AS acctbal,
           CAST(s."mktsegment" AS varchar) AS mktsegment,
           CAST(s."comment" AS varchar) AS comment
    FROM src s
),
history AS (
    SELECT customer_hk, hashdiff, row_number() OVER (PARTITION BY customer_hk ORDER BY load_ts DESC) AS rn
    FROM postgresql.dds.sat_customer
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.customer'
FROM batch b
LEFT JOIN history d ON d.customer_hk = b.customer_hk AND d.rn = 1
WHERE d.hashdiff IS DISTINCT FROM b.hashdiff;

INSERT INTO postgresql.dds.sat_supplier (
    supplier_hk, hashdiff, name, address, phone, acctbal, comment, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
i AS (SELECT s.* FROM postgresql.stg_tpch.lineitem s JOIN o ON s.orderkey = o.orderkey),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.supplier s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.suppkey IN (SELECT suppkey FROM i)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('supplier|' || CAST(s.suppkey AS varchar)))) AS supplier_hk,
           to_hex(sha256(to_utf8(json_format(CAST(ARRAY[
               CAST(CAST(s."name" AS varchar) AS varchar),
               CAST(CAST(s."address" AS varchar) AS varchar),
               CAST(CAST(s."phone" AS varchar) AS varchar),
               CAST(CAST(s."acctbal" AS decimal(18,2)) AS varchar),
               CAST(CAST(s."comment" AS varchar) AS varchar)
           ] AS JSON))))) AS hashdiff,
           CAST(s."name" AS varchar) AS name,
           CAST(s."address" AS varchar) AS address,
           CAST(s."phone" AS varchar) AS phone,
           CAST(s."acctbal" AS decimal(18,2)) AS acctbal,
           CAST(s."comment" AS varchar) AS comment
    FROM src s
),
history AS (
    SELECT supplier_hk, hashdiff, row_number() OVER (PARTITION BY supplier_hk ORDER BY load_ts DESC) AS rn
    FROM postgresql.dds.sat_supplier
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.supplier'
FROM batch b
LEFT JOIN history d ON d.supplier_hk = b.supplier_hk AND d.rn = 1
WHERE d.hashdiff IS DISTINCT FROM b.hashdiff;

INSERT INTO postgresql.dds.sat_part (
    part_hk, hashdiff, name, mfgr, brand, type, size, container, retailprice, comment, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
i AS (SELECT s.* FROM postgresql.stg_tpch.lineitem s JOIN o ON s.orderkey = o.orderkey),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.part s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.partkey IN (SELECT partkey FROM i)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('part|' || CAST(s.partkey AS varchar)))) AS part_hk,
           to_hex(sha256(to_utf8(json_format(CAST(ARRAY[
               CAST(CAST(s."name" AS varchar) AS varchar),
               CAST(CAST(s."mfgr" AS varchar) AS varchar),
               CAST(CAST(s."brand" AS varchar) AS varchar),
               CAST(CAST(s."type" AS varchar) AS varchar),
               CAST(CAST(s."size" AS bigint) AS varchar),
               CAST(CAST(s."container" AS varchar) AS varchar),
               CAST(CAST(s."retailprice" AS decimal(18,2)) AS varchar),
               CAST(CAST(s."comment" AS varchar) AS varchar)
           ] AS JSON))))) AS hashdiff,
           CAST(s."name" AS varchar) AS name,
           CAST(s."mfgr" AS varchar) AS mfgr,
           CAST(s."brand" AS varchar) AS brand,
           CAST(s."type" AS varchar) AS type,
           CAST(s."size" AS bigint) AS size,
           CAST(s."container" AS varchar) AS container,
           CAST(s."retailprice" AS decimal(18,2)) AS retailprice,
           CAST(s."comment" AS varchar) AS comment
    FROM src s
),
history AS (
    SELECT part_hk, hashdiff, row_number() OVER (PARTITION BY part_hk ORDER BY load_ts DESC) AS rn
    FROM postgresql.dds.sat_part
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.part'
FROM batch b
LEFT JOIN history d ON d.part_hk = b.part_hk AND d.rn = 1
WHERE d.hashdiff IS DISTINCT FROM b.hashdiff;

INSERT INTO postgresql.dds.sat_orders (
    orders_hk, hashdiff, orderstatus, totalprice, orderdate, orderpriority, clerk, shippriority, comment, load_ts, record_source
)
WITH src AS (
    SELECT s.* FROM postgresql.stg_tpch.orders s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('orders|' || CAST(s.orderkey AS varchar)))) AS orders_hk,
           to_hex(sha256(to_utf8(json_format(CAST(ARRAY[
               CAST(CAST(s."orderstatus" AS varchar) AS varchar),
               CAST(CAST(s."totalprice" AS decimal(18,2)) AS varchar),
               CAST(CAST(s."orderdate" AS date) AS varchar),
               CAST(CAST(s."orderpriority" AS varchar) AS varchar),
               CAST(CAST(s."clerk" AS varchar) AS varchar),
               CAST(CAST(s."shippriority" AS bigint) AS varchar),
               CAST(CAST(s."comment" AS varchar) AS varchar)
           ] AS JSON))))) AS hashdiff,
           CAST(s."orderstatus" AS varchar) AS orderstatus,
           CAST(s."totalprice" AS decimal(18,2)) AS totalprice,
           CAST(s."orderdate" AS date) AS orderdate,
           CAST(s."orderpriority" AS varchar) AS orderpriority,
           CAST(s."clerk" AS varchar) AS clerk,
           CAST(s."shippriority" AS bigint) AS shippriority,
           CAST(s."comment" AS varchar) AS comment
    FROM src s
),
history AS (
    SELECT orders_hk, hashdiff, row_number() OVER (PARTITION BY orders_hk ORDER BY load_ts DESC) AS rn
    FROM postgresql.dds.sat_orders
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.orders'
FROM batch b
LEFT JOIN history d ON d.orders_hk = b.orders_hk AND d.rn = 1
WHERE d.hashdiff IS DISTINCT FROM b.hashdiff;

INSERT INTO postgresql.dds.sat_partsupp (
    partsupp_lk, hashdiff, availqty, supplycost, comment, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
i AS (SELECT s.* FROM postgresql.stg_tpch.lineitem s JOIN o ON s.orderkey = o.orderkey),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.partsupp s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR CAST(s.partkey AS varchar) || '|' || CAST(s.suppkey AS varchar) IN (SELECT CAST(partkey AS varchar) || '|' || CAST(suppkey AS varchar) FROM i)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('partsupp|' || CAST(s.partkey AS varchar) || '|' || CAST(s.suppkey AS varchar)))) AS partsupp_lk,
           to_hex(sha256(to_utf8(json_format(CAST(ARRAY[
               CAST(CAST(s."availqty" AS bigint) AS varchar),
               CAST(CAST(s."supplycost" AS decimal(18,2)) AS varchar),
               CAST(CAST(s."comment" AS varchar) AS varchar)
           ] AS JSON))))) AS hashdiff,
           CAST(s."availqty" AS bigint) AS availqty,
           CAST(s."supplycost" AS decimal(18,2)) AS supplycost,
           CAST(s."comment" AS varchar) AS comment
    FROM src s
),
history AS (
    SELECT partsupp_lk, hashdiff, row_number() OVER (PARTITION BY partsupp_lk ORDER BY load_ts DESC) AS rn
    FROM postgresql.dds.sat_partsupp
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.partsupp'
FROM batch b
LEFT JOIN history d ON d.partsupp_lk = b.partsupp_lk AND d.rn = 1
WHERE d.hashdiff IS DISTINCT FROM b.hashdiff;

INSERT INTO postgresql.dds.sat_lineitem (
    lineitem_lk, hashdiff, quantity, extendedprice, discount, tax, returnflag, linestatus, shipdate, commitdate, receiptdate, shipinstruct, shipmode, comment, load_ts, record_source
)
WITH o AS (SELECT * FROM postgresql.stg_tpch.orders WHERE orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)),
src AS (
    SELECT s.* FROM postgresql.stg_tpch.lineitem s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.orderkey IN (SELECT orderkey FROM o)
),
batch AS (
    SELECT to_hex(sha256(to_utf8('lineitem|' || CAST(s.orderkey AS varchar) || '|' || CAST(s.partkey AS varchar) || '|' || CAST(s.suppkey AS varchar) || '|' || CAST(s.linenumber AS varchar)))) AS lineitem_lk,
           to_hex(sha256(to_utf8(json_format(CAST(ARRAY[
               CAST(CAST(s."quantity" AS decimal(18,2)) AS varchar),
               CAST(CAST(s."extendedprice" AS decimal(18,2)) AS varchar),
               CAST(CAST(s."discount" AS decimal(18,2)) AS varchar),
               CAST(CAST(s."tax" AS decimal(18,2)) AS varchar),
               CAST(CAST(s."returnflag" AS varchar) AS varchar),
               CAST(CAST(s."linestatus" AS varchar) AS varchar),
               CAST(CAST(s."shipdate" AS date) AS varchar),
               CAST(CAST(s."commitdate" AS date) AS varchar),
               CAST(CAST(s."receiptdate" AS date) AS varchar),
               CAST(CAST(s."shipinstruct" AS varchar) AS varchar),
               CAST(CAST(s."shipmode" AS varchar) AS varchar),
               CAST(CAST(s."comment" AS varchar) AS varchar)
           ] AS JSON))))) AS hashdiff,
           CAST(s."quantity" AS decimal(18,2)) AS quantity,
           CAST(s."extendedprice" AS decimal(18,2)) AS extendedprice,
           CAST(s."discount" AS decimal(18,2)) AS discount,
           CAST(s."tax" AS decimal(18,2)) AS tax,
           CAST(s."returnflag" AS varchar) AS returnflag,
           CAST(s."linestatus" AS varchar) AS linestatus,
           CAST(s."shipdate" AS date) AS shipdate,
           CAST(s."commitdate" AS date) AS commitdate,
           CAST(s."receiptdate" AS date) AS receiptdate,
           CAST(s."shipinstruct" AS varchar) AS shipinstruct,
           CAST(s."shipmode" AS varchar) AS shipmode,
           CAST(s."comment" AS varchar) AS comment
    FROM src s
),
history AS (
    SELECT lineitem_lk, hashdiff, row_number() OVER (PARTITION BY lineitem_lk ORDER BY load_ts DESC) AS rn
    FROM postgresql.dds.sat_lineitem
)
SELECT b.*, CAST(current_timestamp AT TIME ZONE 'UTC' AS timestamp(3)), 'tpch.tiny.lineitem'
FROM batch b
LEFT JOIN history d ON d.lineitem_lk = b.lineitem_lk AND d.rn = 1
WHERE d.hashdiff IS DISTINCT FROM b.hashdiff;

-- 4. Сверка числа строк в источнике и stg_tpch, заказов и позиций за период в DDS.
-- Проверки подсчитывают дубли ключей, записи без сателлитов и нарушения связей.

SELECT 'region' AS src_table, (SELECT count(*) FROM tpch.tiny.region) AS source_rows, (SELECT count(*) FROM postgresql.stg_tpch.region) AS staged_rows
UNION ALL
SELECT 'nation' AS src_table, (SELECT count(*) FROM tpch.tiny.nation) AS source_rows, (SELECT count(*) FROM postgresql.stg_tpch.nation) AS staged_rows
UNION ALL
SELECT 'customer' AS src_table, (SELECT count(*) FROM tpch.tiny.customer) AS source_rows, (SELECT count(*) FROM postgresql.stg_tpch.customer) AS staged_rows
UNION ALL
SELECT 'supplier' AS src_table, (SELECT count(*) FROM tpch.tiny.supplier) AS source_rows, (SELECT count(*) FROM postgresql.stg_tpch.supplier) AS staged_rows
UNION ALL
SELECT 'part' AS src_table, (SELECT count(*) FROM tpch.tiny.part) AS source_rows, (SELECT count(*) FROM postgresql.stg_tpch.part) AS staged_rows
UNION ALL
SELECT 'orders' AS src_table, (SELECT count(*) FROM tpch.tiny.orders) AS source_rows, (SELECT count(*) FROM postgresql.stg_tpch.orders) AS staged_rows
UNION ALL
SELECT 'partsupp' AS src_table, (SELECT count(*) FROM tpch.tiny.partsupp) AS source_rows, (SELECT count(*) FROM postgresql.stg_tpch.partsupp) AS staged_rows
UNION ALL
SELECT 'lineitem' AS src_table, (SELECT count(*) FROM tpch.tiny.lineitem) AS source_rows, (SELECT count(*) FROM postgresql.stg_tpch.lineitem) AS staged_rows;

WITH src AS (
    SELECT s.* FROM postgresql.stg_tpch.orders s
    WHERE CAST(NULLIF('${load_day}', 'ALL') AS date) IS NULL OR s.orderdate = CAST(NULLIF('${load_day}', 'ALL') AS date)
)
SELECT count(DISTINCT s.orderkey) AS expected_orders, count(DISTINCT a.orders_hk) AS loaded_orders,
       count(i.linenumber) AS expected_lines, count(b.lineitem_lk) AS loaded_lines
FROM src s
LEFT JOIN postgresql.stg_tpch.lineitem i ON s.orderkey = i.orderkey
LEFT JOIN postgresql.dds.hub_orders a ON a.orderkey = s.orderkey
LEFT JOIN postgresql.dds.link_lineitem b ON b.orders_hk = a.orders_hk AND b.linenumber = i.linenumber;

SELECT 'hub_region' AS test_name, count(*) - count(DISTINCT region_hk) AS errors FROM postgresql.dds.hub_region
UNION ALL
SELECT 'missing_sat_region', count(*) FROM postgresql.dds.hub_region a LEFT JOIN postgresql.dds.sat_region b ON a.region_hk = b.region_hk WHERE b.region_hk IS NULL
UNION ALL
SELECT 'hub_nation' AS test_name, count(*) - count(DISTINCT nation_hk) AS errors FROM postgresql.dds.hub_nation
UNION ALL
SELECT 'missing_sat_nation', count(*) FROM postgresql.dds.hub_nation a LEFT JOIN postgresql.dds.sat_nation b ON a.nation_hk = b.nation_hk WHERE b.nation_hk IS NULL
UNION ALL
SELECT 'hub_customer' AS test_name, count(*) - count(DISTINCT customer_hk) AS errors FROM postgresql.dds.hub_customer
UNION ALL
SELECT 'missing_sat_customer', count(*) FROM postgresql.dds.hub_customer a LEFT JOIN postgresql.dds.sat_customer b ON a.customer_hk = b.customer_hk WHERE b.customer_hk IS NULL
UNION ALL
SELECT 'hub_supplier' AS test_name, count(*) - count(DISTINCT supplier_hk) AS errors FROM postgresql.dds.hub_supplier
UNION ALL
SELECT 'missing_sat_supplier', count(*) FROM postgresql.dds.hub_supplier a LEFT JOIN postgresql.dds.sat_supplier b ON a.supplier_hk = b.supplier_hk WHERE b.supplier_hk IS NULL
UNION ALL
SELECT 'hub_part' AS test_name, count(*) - count(DISTINCT part_hk) AS errors FROM postgresql.dds.hub_part
UNION ALL
SELECT 'missing_sat_part', count(*) FROM postgresql.dds.hub_part a LEFT JOIN postgresql.dds.sat_part b ON a.part_hk = b.part_hk WHERE b.part_hk IS NULL;

SELECT 'hub_orders' AS test_name, count(*) - count(DISTINCT orders_hk) AS errors FROM postgresql.dds.hub_orders
UNION ALL
SELECT 'missing_sat_orders', count(*) FROM postgresql.dds.hub_orders a LEFT JOIN postgresql.dds.sat_orders b ON a.orders_hk = b.orders_hk WHERE b.orders_hk IS NULL
UNION ALL
SELECT 'link_nation_region' AS test_name, count(*) - count(DISTINCT nation_region_lk) AS errors FROM postgresql.dds.link_nation_region
UNION ALL
SELECT 'link_customer_nation' AS test_name, count(*) - count(DISTINCT customer_nation_lk) AS errors FROM postgresql.dds.link_customer_nation
UNION ALL
SELECT 'link_supplier_nation' AS test_name, count(*) - count(DISTINCT supplier_nation_lk) AS errors FROM postgresql.dds.link_supplier_nation
UNION ALL
SELECT 'link_orders_customer' AS test_name, count(*) - count(DISTINCT orders_customer_lk) AS errors FROM postgresql.dds.link_orders_customer
UNION ALL
SELECT 'link_partsupp' AS test_name, count(*) - count(DISTINCT partsupp_lk) AS errors FROM postgresql.dds.link_partsupp
UNION ALL
SELECT 'missing_sat_partsupp', count(*) FROM postgresql.dds.link_partsupp a LEFT JOIN postgresql.dds.sat_partsupp b ON a.partsupp_lk = b.partsupp_lk WHERE b.partsupp_lk IS NULL
UNION ALL
SELECT 'link_lineitem' AS test_name, count(*) - count(DISTINCT lineitem_lk) AS errors FROM postgresql.dds.link_lineitem
UNION ALL
SELECT 'missing_sat_lineitem', count(*) FROM postgresql.dds.link_lineitem a LEFT JOIN postgresql.dds.sat_lineitem b ON a.lineitem_lk = b.lineitem_lk WHERE b.lineitem_lk IS NULL;

SELECT 'nation_region to nation', count(*) FROM postgresql.dds.link_nation_region a LEFT JOIN postgresql.dds.hub_nation b ON a.nation_hk = b.nation_hk WHERE b.nation_hk IS NULL
UNION ALL
SELECT 'nation_region to region', count(*) FROM postgresql.dds.link_nation_region a LEFT JOIN postgresql.dds.hub_region b ON a.region_hk = b.region_hk WHERE b.region_hk IS NULL
UNION ALL
SELECT 'customer_nation to customer', count(*) FROM postgresql.dds.link_customer_nation a LEFT JOIN postgresql.dds.hub_customer b ON a.customer_hk = b.customer_hk WHERE b.customer_hk IS NULL
UNION ALL
SELECT 'customer_nation to nation', count(*) FROM postgresql.dds.link_customer_nation a LEFT JOIN postgresql.dds.hub_nation b ON a.nation_hk = b.nation_hk WHERE b.nation_hk IS NULL
UNION ALL
SELECT 'supplier_nation to supplier', count(*) FROM postgresql.dds.link_supplier_nation a LEFT JOIN postgresql.dds.hub_supplier b ON a.supplier_hk = b.supplier_hk WHERE b.supplier_hk IS NULL
UNION ALL
SELECT 'supplier_nation to nation', count(*) FROM postgresql.dds.link_supplier_nation a LEFT JOIN postgresql.dds.hub_nation b ON a.nation_hk = b.nation_hk WHERE b.nation_hk IS NULL
UNION ALL
SELECT 'orders_customer to orders', count(*) FROM postgresql.dds.link_orders_customer a LEFT JOIN postgresql.dds.hub_orders b ON a.orders_hk = b.orders_hk WHERE b.orders_hk IS NULL
UNION ALL
SELECT 'orders_customer to customer', count(*) FROM postgresql.dds.link_orders_customer a LEFT JOIN postgresql.dds.hub_customer b ON a.customer_hk = b.customer_hk WHERE b.customer_hk IS NULL
UNION ALL
SELECT 'partsupp to part', count(*) FROM postgresql.dds.link_partsupp a LEFT JOIN postgresql.dds.hub_part b ON a.part_hk = b.part_hk WHERE b.part_hk IS NULL
UNION ALL
SELECT 'partsupp to supplier', count(*) FROM postgresql.dds.link_partsupp a LEFT JOIN postgresql.dds.hub_supplier b ON a.supplier_hk = b.supplier_hk WHERE b.supplier_hk IS NULL;

SELECT 'lineitem to orders', count(*) FROM postgresql.dds.link_lineitem a LEFT JOIN postgresql.dds.hub_orders b ON a.orders_hk = b.orders_hk WHERE b.orders_hk IS NULL
UNION ALL
SELECT 'lineitem to part', count(*) FROM postgresql.dds.link_lineitem a LEFT JOIN postgresql.dds.hub_part b ON a.part_hk = b.part_hk WHERE b.part_hk IS NULL
UNION ALL
SELECT 'lineitem to supplier', count(*) FROM postgresql.dds.link_lineitem a LEFT JOIN postgresql.dds.hub_supplier b ON a.supplier_hk = b.supplier_hk WHERE b.supplier_hk IS NULL
UNION ALL
SELECT 'lineitem to partsupp', count(*) FROM postgresql.dds.link_lineitem a LEFT JOIN postgresql.dds.link_partsupp b ON a.part_hk = b.part_hk AND a.supplier_hk = b.supplier_hk WHERE b.partsupp_lk IS NULL;

-- Итоги по всем загруженным заказам, связям и версиям позиций.
SELECT (SELECT count(*) FROM postgresql.stg_tpch.orders) AS staged_orders,
       (SELECT count(*) FROM postgresql.dds.hub_orders) AS hub_orders,
       (SELECT count(*) FROM postgresql.dds.sat_orders) AS sat_orders,
       (SELECT count(*) FROM postgresql.dds.link_orders_customer) AS order_links,
       (SELECT count(*) FROM postgresql.dds.link_lineitem) AS line_links,
       (SELECT count(*) FROM postgresql.dds.sat_lineitem) AS line_versions;
