# Warehouse Inventory and Supplier Coordination System

ADBMS course project. A stock management system for a distributor with three warehouses. It stops overselling, predicts stockouts, suggests purchase orders and scores suppliers on real delivery performance.

## Database design

- **PostgreSQL + Citus**: one logical database spread over 3 worker nodes, one per warehouse (sharding by `warehouse_id`, reference tables replicated to every node, monthly partitioning of sales history)
- **MongoDB**: supplier contracts and product specs (flexible documents)
- **Redis**: fast cache of live stock levels

![ERD](docs/ERD.png)

## Project structure

| Folder | Contents |
|---|---|
| `db/` | `schema.sql` (12 tables), `citus_setup.sql` (distribution) |
| `backend/` | FastAPI backend |
| `frontend/` | React frontend |
| `tests/` | Concurrency, failover and performance tests |
| `docs/` | ERD and design documents |

## Getting started

1. Install Docker Desktop, Python 3.11+, Node.js and Git.
2. Clone the repo and run `docker compose up` (coming in week 2).
3. Create the tables: `psql -d warehouse -f db/schema.sql`

## Team

| Member | Module |
|---|---|
| Person 1 | Stock, orders and transfers |
| Person 2 | Purchasing and reorder engine |
| Person 3 | Suppliers, login, MongoDB and Redis |

## Workflow

- Never push directly to `main`. Create a branch (`feature/...`, `fix/...`, `docs/...`), push it and open a pull request.
- Every pull request needs one teammate's review before merging.
- Commit messages start with a verb: `Add ...`, `Fix ...`, `Update ...`.
