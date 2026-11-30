// Standalone report script. User data is rendered as escaped HTML by the exporter.
(() => {
  const find = selector => document.querySelector(selector);
  const normalize = value =>
    value
      .normalize('NFD')
      .replace(/[\u0300-\u036f]/g, '')
      .toLocaleLowerCase('pt-BR');
  const tickets = Array.from(
    document.querySelectorAll('tr[data-ticket]'),
    row => ({
      row,
      text: normalize(row.textContent),
      months: row.dataset.months.split(' '),
      contributions: JSON.parse(row.dataset.contributions),
    })
  );
  const months = Array.from(document.querySelectorAll('button[data-month]'));
  const technicianRows = Array.from(
    document.querySelectorAll('[data-rollup] tbody tr')
  );
  const search = find('input[type="search"]');
  const scope = find('#scope');
  const basis = find('#basis');
  const sla = find('#sla');
  const dialog = find('dialog');
  const pageSize = 35;
  let month = '';
  let page = 1;

  function drawTechnicians(matches) {
    if (!technicianRows.length) return;
    const groups = new Map();
    matches.forEach(({ contributions }) => {
      contributions.forEach(([index, counts]) => {
        const totals = groups.get(index) || {};
        Object.entries(counts).forEach(([key, value]) => {
          totals[key] = (totals[key] || 0) + value;
        });
        groups.set(index, totals);
      });
    });
    technicianRows.forEach((row, index) => {
      const totals = groups.get(index);
      row.hidden = !totals;
      if (!totals) return;
      const average = key =>
        totals[key + 'Count']
          ? (totals[key + 'Points'] / totals[key + 'Count']).toFixed(1) +
            '/10 (' +
            totals[key + 'Count'] +
            ')'
          : 'Não foi possível avaliar';
      const { responded, unidentified, alerts, unknownAlerts } = totals;
      let alertSummary = String(alerts);
      if (unknownAlerts === responded + unidentified)
        alertSummary = 'Não apurado';
      else if (unknownAlerts)
        alertSummary += ' · ' + unknownAlerts + ' sem avaliação';
      [
        responded,
        unidentified,
        average('courtesy'),
        average('writing'),
        alertSummary,
      ].forEach((value, column) => {
        row.cells[column + 2].textContent = value;
      });
    });
    find('[data-empty-rollup]').hidden = groups.size > 0;
  }

  function draw() {
    const query = normalize(search.value.trim());
    const matches = tickets.filter(({ row, text, months: activity }) => {
      const inMonth =
        scope?.value === 'opened'
          ? row.dataset.opened === month
          : activity.includes(month);
      return (
        (!month || inMonth) &&
        (!basis.value || basis.value === row.dataset.basis) &&
        (!sla.value || row.dataset.sla === sla.value) &&
        text.includes(query)
      );
    });
    const counts = {
      matched: matches.length,
      within: 0,
      late: 0,
      overdue: 0,
      reviewed: 0,
    };
    let knownSla = 0;
    const pages = Math.max(1, Math.ceil(matches.length / pageSize));
    page = Math.min(page, pages);
    tickets.forEach(({ row }) => {
      row.hidden = true;
      row.classList.remove('matches');
    });
    matches.forEach(({ row }, index) => {
      row.classList.add('matches');
      row.hidden = Math.floor(index / pageSize) !== page - 1;
      if (row.dataset.metric) knownSla += 1;
      if (Object.hasOwn(counts, row.dataset.metric))
        counts[row.dataset.metric] += 1;
      if (row.dataset.reviewed === 'true') counts.reviewed += 1;
    });
    Object.entries(counts).forEach(([key, value]) => {
      const needsSla = ['within', 'late', 'overdue'].includes(key);
      find('[data-count="' + key + '"]').textContent =
        needsSla && !knownSla ? '—' : value;
    });
    const found =
      matches.length === 1
        ? '1 chamado encontrado'
        : matches.length + ' chamados encontrados';
    find('#result-count').textContent =
      found + ' · Prazo verificável em ' + knownSla + ' de ' + matches.length;
    find('#pager').hidden = pages < 2;
    find('#page').textContent = page + ' de ' + pages;
    find('#previous').disabled = page === 1;
    find('#next').disabled = page === pages;
    drawTechnicians(matches);
  }

  function activate(tab, siblings) {
    siblings.forEach(button => {
      const selected = button === tab;
      button.setAttribute('aria-selected', String(selected));
      button.tabIndex = selected ? 0 : -1;
    });
  }
  function filterChanged() {
    page = 1;
    draw();
  }
  search.addEventListener('input', filterChanged);
  basis.addEventListener('change', filterChanged);
  sla.addEventListener('change', filterChanged);
  scope?.addEventListener('change', filterChanged);
  find('#previous').addEventListener('click', () => {
    page -= 1;
    draw();
  });
  find('#next').addEventListener('click', () => {
    page += 1;
    draw();
  });
  document.addEventListener('click', event => {
    const button = event.target.closest('button');
    if (!button) return;
    if (button.hasAttribute('data-detail')) {
      const template = document.getElementById(
        'detail-' + button.dataset.detail
      );
      dialog.replaceChildren(template.content.cloneNode(true));
      dialog.showModal();
    } else if (button.hasAttribute('data-section')) {
      activate(button, dialog.querySelectorAll('[role="tab"]'));
      dialog.querySelectorAll('[role="tabpanel"]').forEach(panel => {
        panel.hidden = panel.id !== button.getAttribute('aria-controls');
      });
    } else if (button.hasAttribute('data-month')) {
      month = button.dataset.month;
      activate(button, months);
      find('#period-panel').setAttribute('aria-labelledby', button.id);
      filterChanged();
    }
  });
  document.addEventListener('keydown', event => {
    if (!event.target.matches('button[role="tab"]')) return;
    const tabs = Array.from(
      event.target.parentElement.querySelectorAll('button[role="tab"]')
    );
    const index = tabs.indexOf(event.target);
    const next = {
      ArrowRight: (index + 1) % tabs.length,
      ArrowLeft: (index + tabs.length - 1) % tabs.length,
      Home: 0,
      End: tabs.length - 1,
    }[event.key];
    if (next == null) return;
    event.preventDefault();
    tabs[next].focus();
    tabs[next].click();
  });
  draw();
})();
