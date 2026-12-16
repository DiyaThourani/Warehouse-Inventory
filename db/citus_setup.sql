-- =====================================================================
-- Week 3: turn the normal database into a distributed one (Citus)
-- Run on the COORDINATOR, after schema.sql, before loading data.
-- Owner: Person 1
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS citus;

-- 1. Connect the three workers (names match docker-compose service names)
SELECT citus_set_coordinator_host('coordinator', 5432);
SELECT citus_add_node('worker1', 5432);
SELECT citus_add_node('worker2', 5432);
SELECT citus_add_node('worker3', 5432);

-- 2. Replication: copy small shared tables to every node
SELECT create_reference_table('warehouses');
SELECT create_reference_table('products');
SELECT create_reference_table('suppliers');
SELECT create_reference_table('supplier_products');
SELECT create_reference_table('users');

-- 3. Sharding: split big tables by warehouse.
--    colocate_with keeps each warehouse's rows of every table on the same node.
SELECT create_distributed_table('inventory',            'warehouse_id');
SELECT create_distributed_table('sales_orders',         'warehouse_id', colocate_with => 'inventory');
SELECT create_distributed_table('sales_order_lines',    'warehouse_id', colocate_with => 'inventory');
SELECT create_distributed_table('purchase_orders',      'warehouse_id', colocate_with => 'inventory');
SELECT create_distributed_table('purchase_order_lines', 'warehouse_id', colocate_with => 'inventory');
SELECT create_distributed_table('demand_history',       'warehouse_id', colocate_with => 'inventory');
SELECT create_distributed_table('stock_transfers',      'from_wh',      colocate_with => 'inventory');

-- 4. One warehouse per node: give each warehouse its own shard ...
SELECT isolate_tenant_to_new_shard('inventory', 'WH-A', 'CASCADE');
SELECT isolate_tenant_to_new_shard('inventory', 'WH-B', 'CASCADE');
SELECT isolate_tenant_to_new_shard('inventory', 'WH-C', 'CASCADE');
--    ... then look up which node each one landed on:
SELECT shardid, nodename
FROM   citus_shards
WHERE  table_name = 'inventory'::regclass
AND    shardid IN (SELECT get_shard_id_for_distribution_column('inventory', w)
                   FROM unnest(ARRAY['WH-A','WH-B','WH-C']) AS w);
--    ... and move any that share a node, for example:
-- SELECT citus_move_shard_placement(<shardid>, 'worker1', 5432, 'worker2', 5432,
--                                   shard_transfer_mode => 'block_writes');

-- 5. Proof for the demo: which node holds which warehouse
SELECT w AS warehouse, s.nodename AS node
FROM   unnest(ARRAY['WH-A','WH-B','WH-C']) AS w
JOIN   citus_shards s
  ON   s.shardid = get_shard_id_for_distribution_column('inventory', w)
 AND   s.table_name = 'inventory'::regclass;
