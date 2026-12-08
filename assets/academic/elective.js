(origin, path, css, data) => {
  if (location.origin !== origin || location.pathname !== path ||
      !document.body || document.getElementById('campushub-elective')) return;

  const host = document.createElement('div');
  host.id = 'campushub-elective';
  const shadow = host.attachShadow({mode: 'closed'});
  const style = document.createElement('style');
  style.textContent = css;
  shadow.append(style);

  function append(parent, tag, text, className) {
    const element = document.createElement(tag);
    element.textContent = text;
    if (className) element.className = className;
    parent.append(element);
    return element;
  }

  const panel = append(shadow, 'details', '', 'elective-panel');
  append(panel, 'summary', '公选课学分', 'elective-toggle');
  const content = append(panel, 'div', '', 'elective-content');
  if (!data.groups.length) {
    append(content, 'p', '暂未读到培养方案的公选课学分。');
  } else {
    const table = append(content, 'table', '', 'elective-table');
    table.setAttribute('aria-label', '公选课各类学分');
    const head = table.createTHead().insertRow();
    for (const name of ['类别', '要求', '已修', '在修', '还差']) {
      append(head, 'th', name).scope = 'col';
    }
    const body = table.createTBody();
    for (const group of data.groups) {
      const row = body.insertRow();
      append(row, 'th', group.name).scope = 'row';
      for (const key of ['required', 'earned', 'studying', 'missing']) {
        const amount = group[key];
        append(row, 'td', amount == null ? '—' : String(Math.round(amount * 100) / 100));
      }
    }

    const label = append(content, 'label', '按课程编号查类别');
    const input = append(label, 'input', '', 'elective-input');
    input.type = 'search';
    input.autocomplete = 'off';
    const result = append(content, 'p', '', 'elective-result');
    result.setAttribute('aria-live', 'polite');
    function showCategory(code) {
      result.textContent = code
        ? (Object.prototype.hasOwnProperty.call(data.courses, code)
          ? data.courses[code]
          : '类别待确认')
        : '';
    }
    input.addEventListener('input', () => showCategory(input.value.trim()));
  }
  document.body.append(host);
}
