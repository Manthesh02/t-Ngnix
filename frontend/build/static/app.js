document.querySelectorAll('#services li').forEach(function (li) {
  var out = li.querySelector('span');
  fetch(li.dataset.path)
    .then(function (r) { return r.json(); })
    .then(function (d) { out.textContent = d.status; out.className = d.status === 'ok' ? 'ok' : 'bad'; })
    .catch(function () { out.textContent = 'unreachable'; out.className = 'bad'; });
});
