'use strict';

/**
 * Repository in-memory: dipakai untuk unit test dan dev lokal (DB_DRIVER=memory).
 * Interface-nya sama persis dengan repo MySQL sehingga route tidak perlu tahu bedanya.
 */
class MemoryRepo {
  constructor() {
    this.rows = new Map();
    this.seq = 0;
    this.driver = 'memory';
    this.failing = false; // dipakai test untuk mensimulasikan DB mati
  }

  check() {
    if (this.failing) {
      const err = new Error('simulated database outage');
      err.code = 'ECONNREFUSED';
      throw err;
    }
  }

  async init() { this.check(); }

  async ping() { this.check(); return true; }

  async list({ type, status, q, limit = 50, offset = 0 } = {}) {
    this.check();
    let rows = [...this.rows.values()];
    if (type) rows = rows.filter((r) => r.type === type);
    if (status) rows = rows.filter((r) => r.status === status);
    if (q) {
      const needle = q.toLowerCase();
      rows = rows.filter((r) => [r.title, r.description, r.location].some((f) => f.toLowerCase().includes(needle)));
    }
    rows.sort((a, b) => b.id - a.id);
    return { total: rows.length, items: rows.slice(offset, offset + limit).map((r) => ({ ...r })) };
  }

  async get(id) {
    this.check();
    const r = this.rows.get(id);
    return r ? { ...r } : null;
  }

  async create(data, { createdBy = null } = {}) {
    this.check();
    const now = new Date().toISOString();
    const row = {
      id: ++this.seq,
      title: data.title,
      description: data.description || '',
      type: data.type,
      status: data.status || 'open',
      location: data.location,
      contact: data.contact,
      occurredOn: data.occurredOn || null,
      photoKey: null,
      createdBy,
      createdAt: now,
      updatedAt: now,
    };
    this.rows.set(row.id, row);
    return { ...row };
  }

  async update(id, data) {
    this.check();
    const row = this.rows.get(id);
    if (!row) return null;
    Object.assign(row, data, { updatedAt: new Date().toISOString() });
    return { ...row };
  }

  async setPhoto(id, photoKey) {
    return this.update(id, { photoKey });
  }

  async remove(id) {
    this.check();
    return this.rows.delete(id);
  }

  async stats() {
    this.check();
    const out = { total: 0, byType: { lost: 0, found: 0 }, byStatus: { open: 0, claimed: 0, closed: 0 } };
    for (const r of this.rows.values()) {
      out.total += 1;
      out.byType[r.type] += 1;
      out.byStatus[r.status] += 1;
    }
    return out;
  }

  async close() {}
}

module.exports = { MemoryRepo };
