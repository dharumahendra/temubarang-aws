'use strict';

const mysql = require('mysql2/promise');

const SCHEMA = `
CREATE TABLE IF NOT EXISTS items (
  id           INT UNSIGNED NOT NULL AUTO_INCREMENT,
  title        VARCHAR(120)  NOT NULL,
  description  VARCHAR(1000) NOT NULL DEFAULT '',
  type         ENUM('lost','found') NOT NULL,
  status       ENUM('open','claimed','closed') NOT NULL DEFAULT 'open',
  location     VARCHAR(120)  NOT NULL,
  contact      VARCHAR(120)  NOT NULL,
  occurred_on  DATE NULL,
  photo_key    VARCHAR(255) NULL,
  created_by   VARCHAR(64)  NULL,
  created_at   TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at   TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  KEY idx_type_status (type, status),
  KEY idx_created_at (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`;

// Pemetaan field API (camelCase) -> kolom DB. Nama kolom TIDAK pernah berasal dari input user.
const COLUMNS = {
  title: 'title',
  description: 'description',
  type: 'type',
  status: 'status',
  location: 'location',
  contact: 'contact',
  occurredOn: 'occurred_on',
  photoKey: 'photo_key',
};

function toIso(v) {
  if (v === null || v === undefined) return null;
  const d = v instanceof Date ? v : new Date(String(v).replace(' ', 'T') + 'Z');
  return Number.isNaN(d.getTime()) ? String(v) : d.toISOString();
}

function mapRow(r) {
  if (!r) return null;
  return {
    id: r.id,
    title: r.title,
    description: r.description,
    type: r.type,
    status: r.status,
    location: r.location,
    contact: r.contact,
    occurredOn: r.occurred_on ? String(r.occurred_on).slice(0, 10) : null,
    photoKey: r.photo_key,
    createdBy: r.created_by,
    createdAt: toIso(r.created_at),
    updatedAt: toIso(r.updated_at),
  };
}

function escapeLike(s) {
  return s.replace(/[\\%_]/g, (c) => `\\${c}`);
}

class MysqlRepo {
  /**
   * @param {object} opts host, port, user, password, database, ssl (objek TLS atau false)
   */
  constructor(opts) {
    this.driver = 'mysql';
    this.pool = mysql.createPool({
      host: opts.host,
      port: opts.port,
      user: opts.user,
      password: opts.password,
      database: opts.database,
      ssl: opts.ssl || undefined,
      connectionLimit: 10,
      waitForConnections: true,
      queueLimit: 50,
      connectTimeout: 5000,
      enableKeepAlive: true,
      dateStrings: true,
      timezone: 'Z',
    });
  }

  async init() {
    await this.pool.query(SCHEMA);
  }

  async ping() {
    const conn = await this.pool.getConnection();
    try {
      await conn.ping();
      return true;
    } finally {
      conn.release();
    }
  }

  async list({ type, status, q, limit = 50, offset = 0 } = {}) {
    const where = [];
    const params = [];
    if (type) { where.push('type = ?'); params.push(type); }
    if (status) { where.push('status = ?'); params.push(status); }
    if (q) {
      const like = `%${escapeLike(q)}%`;
      where.push('(title LIKE ? OR description LIKE ? OR location LIKE ?)');
      params.push(like, like, like);
    }
    const clause = where.length ? `WHERE ${where.join(' AND ')}` : '';
    const [[{ total }]] = await this.pool.query(`SELECT COUNT(*) AS total FROM items ${clause}`, params);
    const [rows] = await this.pool.query(
      `SELECT * FROM items ${clause} ORDER BY id DESC LIMIT ? OFFSET ?`,
      [...params, limit, offset],
    );
    return { total: Number(total), items: rows.map(mapRow) };
  }

  async get(id) {
    const [rows] = await this.pool.execute('SELECT * FROM items WHERE id = ?', [id]);
    return mapRow(rows[0]);
  }

  async create(data, { createdBy = null } = {}) {
    const [res] = await this.pool.execute(
      `INSERT INTO items (title, description, type, status, location, contact, occurred_on, created_by)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
      [
        data.title,
        data.description || '',
        data.type,
        data.status || 'open',
        data.location,
        data.contact,
        data.occurredOn || null,
        createdBy,
      ],
    );
    return this.get(res.insertId);
  }

  async update(id, data) {
    const sets = [];
    const params = [];
    for (const [key, value] of Object.entries(data)) {
      const col = COLUMNS[key];
      if (!col) continue;
      sets.push(`${col} = ?`);
      params.push(value);
    }
    if (sets.length) {
      const [res] = await this.pool.execute(`UPDATE items SET ${sets.join(', ')} WHERE id = ?`, [...params, id]);
      if (res.affectedRows === 0) return null;
    }
    return this.get(id);
  }

  async setPhoto(id, photoKey) {
    return this.update(id, { photoKey });
  }

  async remove(id) {
    const [res] = await this.pool.execute('DELETE FROM items WHERE id = ?', [id]);
    return res.affectedRows > 0;
  }

  async stats() {
    const [rows] = await this.pool.query('SELECT type, status, COUNT(*) AS n FROM items GROUP BY type, status');
    const out = { total: 0, byType: { lost: 0, found: 0 }, byStatus: { open: 0, claimed: 0, closed: 0 } };
    for (const r of rows) {
      const n = Number(r.n);
      out.total += n;
      out.byType[r.type] += n;
      out.byStatus[r.status] += n;
    }
    return out;
  }

  async close() {
    await this.pool.end();
  }
}

module.exports = { MysqlRepo, SCHEMA };
