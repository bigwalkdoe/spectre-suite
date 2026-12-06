"""Enterprise Spectre control-plane dashboard UI (single-file HTML)."""

CONTROL_PLANE_HTML = r"""<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>SPECTRE CONTROL PLANE — Security Observability</title>
  <link rel="stylesheet" href="/styles.css" />
  <script>(function(){try{var t=localStorage.getItem("spectre-theme")||(window.matchMedia&&matchMedia("(prefers-color-scheme: dark)").matches?"dark":"light");document.documentElement.dataset.theme=t;}catch(e){}})();</script>
</head>
<body>
  <a class="skip" href="#main">Skip to content</a>
  <div class="app cp">
    <aside class="sidebar" aria-label="Primary navigation">
      <div class="brand">
        <div class="brand-mark">
          <div class="logo" aria-hidden="true">S</div>
          <div>
            <h1>SPECTRE CONTROL PLANE</h1>
            <p>Security &amp; operations observability</p>
          </div>
        </div>
      </div>
      <nav class="nav">
        <div class="nav-group">
          <div class="nav-label">Monitor</div>
          <a href="#overview" class="active"><span class="dot"></span>Overview</a>
          <a href="#findings"><span class="dot"></span>Findings &amp; Verification</a>
          <a href="#components"><span class="dot"></span>Components</a>
        </div>
        <div class="nav-group">
          <div class="nav-label">Operations</div>
          <a href="#actions"><span class="dot"></span>Actions Registry</a>
          <a href="#runs"><span class="dot"></span>Run History</a>
          <a href="#backup"><span class="dot"></span>Backup &amp; State</a>
        </div>
      </nav>
      <div class="sidebar-foot">
        <div><strong>Read-only dashboard.</strong></div>
        <div style="margin-top:4px">Execute actions from an authorized terminal: <span class="mono">spectre run &lt;job&gt;</span></div>
      </div>
    </aside>

    <div class="shell">
      <header class="topbar">
        <div class="topbar-inner">
          <div class="page-title">
            <h2>Security Overview</h2>
            <p>Dispatch health, monitoring reachability, verification findings, and recent run history. Data via <span class="mono">/api/control-plane/overview</span>.</p>
          </div>
          <div class="toolbar" role="toolbar" aria-label="Dashboard controls">
            <button type="button" onclick="setKey()">API Key</button>
            <button type="button" onclick="toggleTheme()">Theme</button>
            <button type="button" class="primary" onclick="refreshAll()">Refresh</button>
            <span id="stamp" class="stamp" aria-live="polite">Not loaded</span>
          </div>
        </div>
      </header>

      <main id="main">
        <div class="banner" role="note"><strong>Observability only.</strong> This control-plane view surfaces health, dispatch state, monitoring reachability, backup markers, and run history. It does not execute actions. Use <span class="mono">python -m spectre.cli.main run &lt;job&gt;</span> from an authorized terminal session.</div>

        <section id="overview" class="kpis section-anchor" aria-label="Key indicators">
          <div class="panel kpi"><div class="kpi-label">Control Status</div><div id="kpiHealth" class="kpi-value muted">—</div><div id="kpiHealthSub" class="kpi-sub">Waiting for data</div></div>
          <div class="panel kpi"><div class="kpi-label">Dispatch Registry</div><div id="kpiJobs" class="kpi-value" style="color:var(--accent)">—</div><div id="kpiJobsSub" class="kpi-sub">Jobs / groups</div></div>
          <div class="panel kpi"><div class="kpi-label">Monitoring Reachability</div><div id="kpiMon" class="kpi-value muted">—</div><div id="kpiMonSub" class="kpi-sub">Probed endpoints</div></div>
          <div class="panel kpi"><div class="kpi-label">Recent Runs</div><div id="kpiRuns" class="kpi-value muted">—</div><div id="kpiRunsSub" class="kpi-sub">History window</div></div>
        </section>

        <section id="findings" class="grid-2 section-anchor">
          <div id="components" class="panel">
            <div class="panel-h"><h3>Monitored Components</h3><span id="compCount" class="hint"></span></div>
            <div class="panel-b"><div id="componentsBody" class="list"><div class="empty">Loading…</div></div></div>
          </div>
          <div class="panel">
            <div class="panel-h"><h3>Dispatch Verification</h3><span class="hint">Blocking/advisory findings</span></div>
            <div class="panel-b"><pre id="findingsBody">Loading…</pre></div>
          </div>
        </section>

        <section id="actions" class="panel section-anchor">
          <div class="panel-h"><h3>Actions Registry</h3><span class="hint">Gated execution — confirm required</span></div>
          <div class="panel-b">
            <div class="filters">
              <input id="q" type="search" placeholder="Search by name, group, summary, or action…" oninput="renderActions()" aria-label="Filter actions" />
              <select id="group" onchange="renderActions()" aria-label="Filter by group"><option value="">All groups</option></select>
              <label class="muted"><input type="checkbox" id="mutOnly" onchange="renderActions()" /> Mutating/sudo only</label>
            </div>
            <div class="table-wrap"><table aria-label="Dispatch actions registry">
              <thead><tr><th>Job</th><th>Group</th><th>Properties</th><th>Schedule</th><th>Summary</th><th>Terminal command</th><th>Run</th></tr></thead>
              <tbody id="actionsBody"><tr><td colspan="7" class="empty">Loading…</td></tr></tbody>
            </table></div>
          </div>
        </section>

        <section id="runs" class="grid-2 section-anchor">
          <div class="panel">
            <div class="panel-h"><h3>Recent Run History</h3><span class="hint">Latest dispatch runs</span></div>
            <div class="panel-b"><div class="table-wrap"><table aria-label="Recent runs">
              <thead><tr><th>Started (UTC)</th><th>Action</th><th>Status</th><th>Duration</th><th>Trigger</th><th>Commit</th></tr></thead>
              <tbody id="runsBody"><tr><td colspan="6" class="empty">Loading…</td></tr></tbody>
            </table></div></div>
          </div>
          <div id="backup" class="panel">
            <div class="panel-h"><h3>Backup &amp; State Markers</h3><span class="hint">Operational markers</span></div>
            <div class="panel-b"><pre id="backupBody">Loading…</pre></div>
          </div>
        </section>

        <section id="system" class="grid-2 section-anchor">
          <div class="panel">
            <div class="panel-h"><h3>Agent Status</h3><span id="agentCount" class="hint"></span></div>
            <div class="panel-b"><div id="agentsBody" class="list"><div class="empty">Loading…</div></div></div>
          </div>
          <div class="panel">
            <div class="panel-h"><h3>Workflows</h3><span id="wfCount" class="hint"></span></div>
            <div class="panel-b"><div id="workflowsBody" class="list"><div class="empty">Loading…</div></div></div>
          </div>
        </section>

        <section class="panel" id="errorCard" hidden>
          <div class="panel-h"><h3>Last Error</h3></div>
          <div class="panel-b"><div id="errorText" class="errbox"></div></div>
        </section>
      </main>

      <div id="runModal" class="modal" hidden>
        <div class="modal-card" role="dialog" aria-modal="true" aria-labelledby="runTitle">
          <div class="modal-h">
            <h3 id="runTitle">Run action</h3>
            <button class="modal-x" onclick="closeRunModal()" aria-label="Close">×</button>
          </div>
          <div class="modal-b" id="runBody">Loading…</div>
          <div class="modal-f">
            <button class="btn" onclick="closeRunModal()">Cancel</button>
            <button class="btn primary" id="runConfirmBtn" onclick="confirmRun()" disabled>Confirm &amp; run</button>
          </div>
        </div>
      </div>
    </div>
  </div>

<script>
const KEY = 'spectre_api_key';
let OVERVIEW = null, ACTIONS = [];

function getKey() {
  let k = sessionStorage.getItem(KEY);
  if (!k) { k = prompt('Spectre API key (X-API-Key):') || ''; if (k) sessionStorage.setItem(KEY, k); }
  return k;
}
function setKey() {
  const k = prompt('Spectre API key (X-API-Key):', sessionStorage.getItem(KEY) || '');
  if (k !== null) { if (k) sessionStorage.setItem(KEY, k); else sessionStorage.removeItem(KEY); }
  refreshAll();
}
function toggleTheme() {
  const h = document.documentElement;
  const next = h.dataset.theme === 'dark' ? 'light' : 'dark';
  h.dataset.theme = next;
  try { localStorage.setItem('spectre-theme', next); } catch (e) {}
}
async function api(path, opts = {}) {
  const k = getKey();
  if (!k) throw new Error('No API key configured. Use “API Key” to set X-API-Key for this session.');
  const r = await fetch(path, { ...opts, headers: { 'X-API-Key': k, 'Content-Type': 'application/json', ...(opts.headers || {}) } });
  const t = await r.text();
  let j; try { j = JSON.parse(t); } catch { j = { raw: t }; }
  if (!r.ok) throw new Error(j?.detail?.error || j?.detail || j?.error || t || ('HTTP ' + r.status));
  return j;
}
function esc(s) { return String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])); }
function statusClass(s) {
  const v = String(s || '').toLowerCase();
  if (['ok','success','healthy','up'].includes(v)) return 's-ok';
  if (['degraded','warn','warning'].includes(v)) return 's-warn';
  if (['error','crit','critical','failed','down'].includes(v)) return 's-crit';
  return 's-unknown';
}
function badge(s) { const t = String(s ?? 'unknown'); return `<span class="status ${statusClass(t)}">${esc(t)}</span>`; }
function fmtTime(iso) {
  if (!iso) return '—';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return esc(String(iso).replace('T',' ').slice(0,19));
  return esc(d.toISOString().replace('T',' ').slice(0,19)) + 'Z';
}
function showError(msg) {
  const card = document.getElementById('errorCard');
  const text = document.getElementById('errorText');
  if (!msg) { card.hidden = true; text.textContent = ''; return; }
  card.hidden = false; text.textContent = String(msg);
}

function renderOverview(d) {
  OVERVIEW = d;
  showError(null);
  const h = d.health || {};
  const hStatus = String(h.status || 'unknown');
  document.getElementById('kpiHealth').innerHTML = badge(hStatus);
  document.getElementById('kpiHealthSub').textContent = `Blocking findings: ${h.blocking_findings ?? '—'}`;
  document.getElementById('kpiJobs').textContent = d.dispatch?.job_count ?? '—';
  document.getElementById('kpiJobsSub').textContent = `Groups: ${Object.keys(d.dispatch?.groups || {}).length}`;
  document.getElementById('kpiMon').innerHTML = `${esc(String(h.monitoring_up ?? 0))}<span class="muted"> / ${esc(String(h.monitoring_total ?? 0))}</span>`;
  document.getElementById('kpiMonSub').textContent = 'Endpoints responding';
  const runs = Array.isArray(d.recent_runs) ? d.recent_runs : [];
  document.getElementById('kpiRuns').textContent = String(runs.length);
  const ok = runs.filter(r => ['success','ok'].includes(String(r.status||'').toLowerCase())).length;
  const failed = runs.filter(r => ['failed','error','crit'].includes(String(r.status||'').toLowerCase())).length;
  document.getElementById('kpiRunsSub').textContent = `Success: ${ok} · Failed: ${failed}`;

  const monitoring = Array.isArray(d.monitoring) ? d.monitoring : [];
  document.getElementById('compCount').textContent = monitoring.length ? `${monitoring.length} components` : '';
  const comps = monitoring.map(c => {
    const url = c.url ? `<div class="muted mono" style="font-size:11px;margin-top:2px">${esc(c.url)}</div>` : '';
    const lat = (c.latency_ms === 0 || c.latency_ms) ? `<span class="muted" style="font-size:11px">${esc(c.latency_ms)} ms</span>` : '';
    const err = c.error ? `<div style="color:var(--crit);font-size:11px;margin-top:4px">${esc(c.error)}</div>` : '';
    return `<div class="list-row"><div><div><strong>${esc(c.name || 'component')}</strong> <span class="muted">${esc(c.kind || '')}</span></div>${url}${err}</div><div style="text-align:right">${badge(c.status)}<div>${lat}</div></div></div>`;
  }).join('');
  document.getElementById('componentsBody').innerHTML = comps || '<div class="empty">No monitoring probes reported.</div>';

  const verify = d.dispatch?.verify || {};
  const vSummary = {
    blocking: verify.blocking ?? '—',
    advisory: verify.advisory ?? '—',
    generated_at: d.generated_at || null,
    findings: Array.isArray(verify.findings) ? verify.findings : verify.findings
  };
  document.getElementById('findingsBody').textContent = JSON.stringify(vSummary, null, 2);
  document.getElementById('backupBody').textContent = JSON.stringify(d.backup || {}, null, 2);

  const rb = document.getElementById('runsBody');
  rb.innerHTML = runs.map(r => {
    const st = (r && r.error && !r.action) ? 'error' : (r.status || 'unknown');
    const dur = (r.duration_ms === 0 || r.duration_ms) ? esc(r.duration_ms) + ' ms' : '—';
    return `<tr><td class="mono">${fmtTime(r.started_at)}</td><td class="mono">${esc(r.action || r.error || '—')}</td><td>${badge(st)}</td><td class="mono">${dur}</td><td>${esc(r.trigger || '—')}</td><td class="mono">${esc((r.git_commit || '').slice(0, 12) || '—')}</td></tr>`;
  }).join('') || '<tr><td colspan="6" class="empty">No run history available.</td></tr>';
}

function renderActions() {
  const q = (document.getElementById('q').value || '').toLowerCase();
  const g = document.getElementById('group').value;
  const mut = document.getElementById('mutOnly').checked;
  const rows = ACTIONS.filter(a => (!g || a.group === g) && (!mut || a.mutates || a.sudo) && (!q || [a.name, a.group, a.summary, a.action].join(' ').toLowerCase().includes(q)));
  document.getElementById('actionsBody').innerHTML = rows.map(a => {
    const props = [a.sudo ? badge('sudo') : '', a.mutates ? badge('mutating') : badge('read-only'), a.concurrency ? `<span class="status s-unknown">${esc(a.concurrency)}</span>` : ''].filter(Boolean).join(' ');
    const cmd = `spectre run ${a.name || ''}`;
    return `<tr><td class="mono">${esc(a.name)}</td><td>${esc(a.group || '—')}</td><td>${props}</td><td class="mono">${esc(a.schedule_hint || 'manual')}</td><td>${esc(a.summary || '—')}</td><td class="mono">${esc(cmd)}</td><td><button class="btn" onclick="runJob('${esc(a.name)}')">Run</button></td></tr>`;
  }).join('') || '<tr><td colspan="7" class="empty">No matching actions.</td></tr>';
}

async function loadActions() {
  const d = await api('/api/control-plane/actions');
  ACTIONS = Array.isArray(d.actions) ? d.actions : [];
  const sel = document.getElementById('group');
  const gs = [...new Set(ACTIONS.map(a => a.group).filter(Boolean))].sort();
  sel.innerHTML = '<option value="">All groups</option>' + gs.map(g => `<option value="${esc(g)}">${esc(g)}</option>`).join('');
  renderActions();
}

async function loadSystem() {
  try {
    const st = await api('/api/system/status');
    const names = Object.keys(st || {});
    document.getElementById('agentCount').textContent = names.length ? `${names.length} agents` : '';
    document.getElementById('agentsBody').innerHTML = names.map(n => {
      const o = st[n] || {};
      const status = o.status || (o.error ? 'error' : 'unknown');
      const err = o.error ? `<div style="color:var(--crit);font-size:11px;margin-top:4px">${esc(o.error)}</div>` : '';
      return `<div class="list-row"><div><strong>${esc(n)}</strong>${err}</div><div>${badge(status)}</div></div>`;
    }).join('') || '<div class="empty">No agents registered.</div>';
  } catch (e) { document.getElementById('agentsBody').innerHTML = `<div class="empty">Unavailable: ${esc(e.message)}</div>`; }
  try {
    const wf = await api('/api/workflows');
    const names = Array.isArray(wf.workflows) ? wf.workflows : [];
    document.getElementById('wfCount').textContent = names.length ? `${names.length} workflows` : '';
    document.getElementById('workflowsBody').innerHTML = names.map(n => `<div class="list-row"><div><strong>${esc(n)}</strong></div></div>`).join('') || '<div class="empty">No workflows loaded.</div>';
  } catch (e) { document.getElementById('workflowsBody').innerHTML = `<div class="empty">Unavailable: ${esc(e.message)}</div>`; }
}

async function refreshAll(loadActs = true) {
  const stamp = document.getElementById('stamp');
  stamp.textContent = 'Refreshing…';
  try {
    const o = await api('/api/control-plane/overview');
    renderOverview(o);
    if (loadActs) await loadActions();
    await loadSystem();
    stamp.textContent = 'Updated ' + new Date().toLocaleTimeString() + ' (auto 30s)';
  } catch (e) {
    stamp.textContent = 'Refresh failed';
    showError(e && e.message ? e.message : String(e));
  }
}

let RUN = null; // { job, preview }

function runJob(job) {
  RUN = { job, preview: null };
  const btn = document.getElementById('runConfirmBtn');
  btn.textContent = 'Confirm & run'; btn.disabled = true; btn.onclick = confirmRun;
  document.getElementById('runTitle').textContent = 'Run: ' + job;
  document.getElementById('runBody').textContent = 'Loading preview…';
  document.getElementById('runModal').hidden = false;
  api(`/api/control-plane/actions/${encodeURIComponent(job)}/run`, {
    method: 'POST', body: JSON.stringify({ confirm: false, trigger: 'dashboard' })
  }).then(p => { RUN.preview = p; renderRunPreview(p); })
    .catch(e => { document.getElementById('runBody').innerHTML = `<div class="errbox">${esc(e.message)}</div>`; });
}

function renderRunPreview(p) {
  const g = p.gates || {};
  const mutBlocked = p.mutates && !g.mutations_enabled;
  const sudoBlocked = p.sudo && (!g.sudo_enabled || !g.root);
  const blocked = mutBlocked || sudoBlocked;
  const props = [p.sudo ? badge('sudo') : '', p.mutates ? badge('mutating') : badge('read-only')].filter(Boolean).join(' ');
  const rows = [
    ['Summary', esc(p.summary || '—')],
    ['Group', esc(p.group || '—')],
    ['Properties', props],
    ['Resolved', `<span class="mono">${esc(p.resolved || '—')}</span>`],
    ['Commit', `<span class="mono">${esc((p.commit || '').slice(0, 12) || '—')}</span>${p.dirty ? ' <span class="status s-warn">dirty</span>' : ''}`],
    ['Timeout', esc(p.timeout ?? '—') + 's'],
  ].map(([k, v]) => `<dt>${k}</dt><dd>${v}</dd>`).join('');
  const gates = `<div class="gate">mutations ${g.mutations_enabled ? badge('enabled') : badge('disabled')}</div>`
    + `<div class="gate">sudo ${g.sudo_enabled ? badge('enabled') : badge('disabled')}</div>`
    + `<div class="gate">root ${g.root ? badge('yes') : badge('no')}</div>`;
  const reason = blocked
    ? `<div class="errbox" style="margin-top:12px">Blocked: ${esc(mutBlocked ? 'mutations are disabled on the host' : 'this action needs root/sudo, which is unavailable')}. ${esc(p.reason || '')}</div>`
    : `<div class="muted" style="margin-top:12px">${esc(p.reason || '')}</div>`;
  document.getElementById('runBody').innerHTML =
    `<dl class="kv">${rows}</dl><div>${gates}</div>${reason}`
    + `<div class="out"><label class="muted">Args (space-separated, optional)<br><input id="runArgs" type="text" style="width:100%;margin-top:4px;border-radius:10px;padding:8px 10px" placeholder="e.g. --dry-run" /></label></div>`;
  document.getElementById('runConfirmBtn').disabled = blocked;
}

async function confirmRun() {
  if (!RUN || !RUN.preview) return;
  const btn = document.getElementById('runConfirmBtn');
  btn.disabled = true; btn.textContent = 'Running…';
  const raw = (document.getElementById('runArgs')?.value || '').trim();
  const args = raw ? raw.split(/\s+/) : [];
  try {
    const res = await api(`/api/control-plane/actions/${encodeURIComponent(RUN.job)}/run`, {
      method: 'POST', body: JSON.stringify({ confirm: true, args, trigger: 'dashboard' })
    });
    renderRunResult(res);
  } catch (e) {
    document.getElementById('runBody').innerHTML = `<div class="errbox">${esc(e.message)}</div>`;
    btn.textContent = 'Confirm & run'; btn.disabled = false;
  }
}

function renderRunResult(res) {
  const out = (res.stdout_tail || '').trim();
  const err = (res.stderr_tail || '').trim();
  document.getElementById('runBody').innerHTML =
    `<div>${badge(res.status)} <span class="muted">exit ${esc(res.exit_code ?? '—')} · ${esc(res.duration_ms ?? '—')} ms</span></div>`
    + (out ? `<div class="out"><div class="muted">stdout</div><pre>${esc(out)}</pre></div>` : '')
    + (err ? `<div class="out"><div class="muted">stderr</div><pre>${esc(err)}</pre></div>` : '');
  const btn = document.getElementById('runConfirmBtn');
  btn.textContent = 'Close'; btn.disabled = false; btn.onclick = closeRunModal;
  refreshAll(false);
}

function closeRunModal() { document.getElementById('runModal').hidden = true; RUN = null; }
document.addEventListener('keydown', e => { if (e.key === 'Escape') closeRunModal(); });

refreshAll();
setInterval(() => refreshAll(false), 30000);
</script>
</body></html>
"""
