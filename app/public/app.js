'use strict';

(() => {
  const $ = (sel) => document.querySelector(sel);
  const TYPE_LABEL = { lost: 'Hilang', found: 'Ditemukan' };
  const STATUS_LABEL = { open: 'Terbuka', claimed: 'Diklaim', closed: 'Ditutup' };
  const recent = [];
  const keyInput = $('#api-key');
  keyInput.value = sessionStorage.getItem('tb-api-key') || '';
  keyInput.addEventListener('input', () => {
    sessionStorage.setItem('tb-api-key', keyInput.value.trim());
    load();
  });

  function toast(msg, isError = false) {
    const t = $('#toast');
    t.textContent = msg;
    t.className = isError ? 'toast error' : 'toast';
    t.hidden = false;
    clearTimeout(toast.timer);
    toast.timer = setTimeout(() => { t.hidden = true; }, 3500);
  }

  function trackServer(res) {
    const id = res.headers.get('X-Served-By');
    if (!id) return;
    $('#served-by').textContent = id;
    $('#served-az').textContent = `(${res.headers.get('X-Served-AZ') || '-'})`;
    recent.push(id);
    while (recent.length > 10) recent.shift();
    const chips = $('#lb-chips');
    chips.replaceChildren(...recent.map((r) => {
      const c = document.createElement('span');
      c.className = 'chip';
      c.textContent = r.slice(-6);
      c.title = r;
      c.style.setProperty('--h', String([...r].reduce((a, ch) => (a * 31 + ch.charCodeAt(0)) % 360, 7)));
      return c;
    }));
  }

  async function api(path, opts = {}) {
    const headers = { ...(opts.headers || {}) };
    const key = keyInput.value.trim();
    if (key && opts.auth) headers['x-api-key'] = key;
    if (opts.json !== undefined) {
      headers['Content-Type'] = 'application/json';
      opts.body = JSON.stringify(opts.json);
    }
    const res = await fetch(path, { method: opts.method || 'GET', headers, body: opts.body });
    trackServer(res);
    if (res.status === 204) return null;
    const data = await res.json().catch(() => ({}));
    if (!res.ok) {
      const detail = Array.isArray(data.details) ? `: ${data.details.join('; ')}` : '';
      throw new Error(`${res.status} ${data.error || res.statusText}${detail}`);
    }
    return data;
  }

  function fmtDate(s) {
    if (!s) return '-';
    return new Date(`${s.slice(0, 10)}T00:00:00`).toLocaleDateString('id-ID', { day: 'numeric', month: 'short', year: 'numeric' });
  }

  function card(item) {
    const node = $('#card-tpl').content.firstElementChild.cloneNode(true);
    node.querySelector('.title').textContent = item.title;
    node.querySelector('.desc').textContent = item.description || '';
    node.querySelector('.loc').textContent = item.location;
    node.querySelector('.date').textContent = fmtDate(item.occurredOn);
    node.querySelector('.contact').textContent = item.contact;
    const t = node.querySelector('.badge.type');
    t.textContent = TYPE_LABEL[item.type];
    t.classList.add(item.type);
    const s = node.querySelector('.badge.status');
    s.textContent = STATUS_LABEL[item.status];
    s.classList.add(item.status);
    node.querySelector('.meta').textContent = `#${item.id} - dicatat oleh ${item.createdBy || '-'}`;
    if (item.hasPhoto) {
      const img = document.createElement('img');
      img.alt = item.title;
      img.loading = 'lazy';
      img.src = `${item.photoUrl}?v=${encodeURIComponent(item.updatedAt)}`;
      node.querySelector('.photo').replaceChildren(img);
    }
    if (keyInput.value.trim()) node.querySelector('.actions').append(...adminButtons(item));
    return node;
  }

  function button(label, cls, onClick) {
    const b = document.createElement('button');
    b.type = 'button';
    b.textContent = label;
    b.className = cls;
    b.addEventListener('click', onClick);
    return b;
  }

  function adminButtons(item) {
    const out = [];
    if (item.status === 'open') {
      out.push(button('Tandai diklaim', 'small', () => patch(item.id, { status: 'claimed' })));
    }
    if (item.status !== 'closed') {
      out.push(button('Tutup', 'small ghost', () => patch(item.id, { status: 'closed' })));
    }
    const file = document.createElement('input');
    file.type = 'file';
    file.accept = 'image/jpeg,image/png,image/webp';
    file.hidden = true;
    file.addEventListener('change', () => {
      if (file.files[0]) uploadPhoto(item.id, file.files[0]).catch((e) => toast(e.message, true));
    });
    out.push(file, button('Foto', 'small ghost', () => file.click()));
    // Hapus memakai konfirmasi dua klik (tanpa dialog browser)
    const del = button('Hapus', 'small danger', async () => {
      if (!del.dataset.armed) {
        del.dataset.armed = '1';
        del.textContent = 'Yakin hapus?';
        setTimeout(() => { delete del.dataset.armed; del.textContent = 'Hapus'; }, 3000);
        return;
      }
      try {
        await api(`/api/items/${item.id}`, { method: 'DELETE', auth: true });
        toast(`Laporan #${item.id} dihapus`);
        load();
      } catch (e) { toast(e.message, true); }
    });
    out.push(del);
    return out;
  }

  async function patch(id, body) {
    try {
      await api(`/api/items/${id}`, { method: 'PATCH', json: body, auth: true });
      toast(`Laporan #${id} diperbarui`);
      load();
    } catch (e) { toast(e.message, true); }
  }

  async function uploadPhoto(id, file) {
    const fd = new FormData();
    fd.append('photo', file);
    await api(`/api/items/${id}/photo`, { method: 'POST', body: fd, auth: true });
    toast(`Foto laporan #${id} tersimpan di S3`);
    load();
  }

  let loading = 0;
  async function load() {
    const ticket = ++loading;
    const params = new URLSearchParams();
    const q = $('#f-q').value.trim();
    if (q) params.set('q', q);
    if ($('#f-type').value) params.set('type', $('#f-type').value);
    if ($('#f-status').value) params.set('status', $('#f-status').value);
    try {
      const [list, stats] = await Promise.all([api(`/api/items?${params}`), api('/api/stats')]);
      if (ticket !== loading) return;
      $('#items').replaceChildren(...list.items.map(card));
      $('#empty').hidden = list.items.length > 0;
      $('#st-total').textContent = stats.total;
      $('#st-lost').textContent = stats.byType.lost;
      $('#st-found').textContent = stats.byType.found;
      $('#st-claimed').textContent = stats.byStatus.claimed;
    } catch (e) {
      toast(`Gagal memuat data: ${e.message}`, true);
    }
  }

  async function heartbeat() {
    try {
      const res = await fetch('/health/ready', { cache: 'no-store' });
      trackServer(res);
      const data = await res.json();
      $('#db-dot').className = `dot ${data.db === 'up' ? 'up' : 'down'}`;
      $('#db-dot').title = `database: ${data.db}`;
      $('#app-version').textContent = `v${data.version}`;
    } catch {
      $('#db-dot').className = 'dot down';
    }
  }

  $('#create-form').addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const form = ev.target;
    const fd = new FormData(form);
    const body = {};
    for (const k of ['title', 'type', 'location', 'contact', 'description', 'occurredOn']) {
      const v = String(fd.get(k) || '').trim();
      if (v) body[k] = v;
    }
    try {
      const item = await api('/api/items', { method: 'POST', json: body, auth: true });
      const photo = fd.get('photo');
      if (photo && photo.size) await uploadPhoto(item.id, photo);
      toast(`Laporan #${item.id} tersimpan`);
      form.reset();
      load();
    } catch (e) { toast(e.message, true); }
  });

  let debounce;
  $('#f-q').addEventListener('input', () => { clearTimeout(debounce); debounce = setTimeout(load, 300); });
  $('#f-type').addEventListener('change', load);
  $('#f-status').addEventListener('change', load);
  $('#btn-refresh').addEventListener('click', load);

  load();
  heartbeat();
  setInterval(heartbeat, 3000);
})();
