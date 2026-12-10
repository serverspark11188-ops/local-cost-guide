// Small progressive enhancements. The site works without JavaScript.
(function () {
  'use strict';

  // ---- install as an app (Android/Chrome shows a prompt; iPhone uses Share > Add to Home Screen)
  var installBtn = document.getElementById('install');
  var deferred = null;
  window.addEventListener('beforeinstallprompt', function (e) {
    e.preventDefault(); deferred = e;
    if (installBtn) installBtn.style.display = 'inline-flex';
  });
  if (installBtn) {
    var isIOS = /iphone|ipad|ipod/i.test(navigator.userAgent);
    var standalone = window.matchMedia('(display-mode: standalone)').matches || navigator.standalone;
    if (isIOS && !standalone) installBtn.style.display = 'inline-flex';
    installBtn.addEventListener('click', function () {
      if (deferred) { deferred.prompt(); deferred = null; installBtn.style.display = 'none'; }
      else alert('To install on iPhone: tap the Share button, then "Add to Home Screen".');
    });
  }
  if ('serviceWorker' in navigator && location.protocol.indexOf('http') === 0) {
    var swUrl = (document.body.getAttribute('data-root') || './') + 'sw.js';
    navigator.serviceWorker.register(swUrl).catch(function () {});
  }

  // ---- sortable tables
  Array.prototype.forEach.call(document.querySelectorAll('table.sortable'), function (table) {
    var ths = table.querySelectorAll('th[data-sort]');
    Array.prototype.forEach.call(ths, function (th, idx) {
      th.addEventListener('click', function () {
        var col = Array.prototype.indexOf.call(th.parentNode.children, th);
        var tbody = table.tBodies[0];
        var rows = Array.prototype.slice.call(tbody.rows);
        var asc = th.getAttribute('data-dir') !== 'asc';
        Array.prototype.forEach.call(ths, function (o) { o.removeAttribute('data-dir'); });
        th.setAttribute('data-dir', asc ? 'asc' : 'desc');
        rows.sort(function (a, b) {
          var x = a.cells[col].getAttribute('data-v') || a.cells[col].textContent;
          var y = b.cells[col].getAttribute('data-v') || b.cells[col].textContent;
          var nx = parseFloat(x), ny = parseFloat(y);
          var r = (!isNaN(nx) && !isNaN(ny)) ? nx - ny : String(x).localeCompare(String(y));
          return asc ? r : -r;
        });
        rows.forEach(function (r) { tbody.appendChild(r); });
      });
    });
  });

  // ---- filter boxes: <input data-filter="#target"> hides non-matching [data-text] items
  Array.prototype.forEach.call(document.querySelectorAll('input[data-filter]'), function (input) {
    var target = document.querySelector(input.getAttribute('data-filter'));
    if (!target) return;
    input.addEventListener('input', function () {
      var q = input.value.trim().toLowerCase();
      Array.prototype.forEach.call(target.querySelectorAll('[data-text]'), function (el) {
        el.classList.toggle('hidden', q && el.getAttribute('data-text').indexOf(q) === -1);
      });
      Array.prototype.forEach.call(target.querySelectorAll('details.group'), function (d) {
        if (q) d.open = !!d.querySelector('[data-text]:not(.hidden)');
      });
    });
  });

  // ---- "near me": distance to every place, nearest first
  function miles(a, b, c, d) {
    var R = 3958.8, toR = Math.PI / 180;
    var dLat = (c - a) * toR, dLon = (d - b) * toR;
    var h = Math.sin(dLat / 2) * Math.sin(dLat / 2) + Math.cos(a * toR) * Math.cos(c * toR) * Math.sin(dLon / 2) * Math.sin(dLon / 2);
    return 2 * R * Math.asin(Math.sqrt(h));
  }
  Array.prototype.forEach.call(document.querySelectorAll('[data-nearme]'), function (btn) {
    btn.addEventListener('click', function () {
      if (!navigator.geolocation) { alert('Location is not available in this browser.'); return; }
      btn.textContent = 'Finding you...';
      navigator.geolocation.getCurrentPosition(function (pos) {
        var lat = pos.coords.latitude, lon = pos.coords.longitude;
        var scope = document.querySelector(btn.getAttribute('data-nearme'));
        Array.prototype.forEach.call(scope.querySelectorAll('ul.places'), function (ul) {
          var items = Array.prototype.slice.call(ul.children);
          items.forEach(function (li) {
            var d = miles(lat, lon, parseFloat(li.getAttribute('data-lat')), parseFloat(li.getAttribute('data-lon')));
            li.setAttribute('data-d', d);
            var tag = li.querySelector('.dist');
            if (tag) tag.textContent = d.toFixed(1) + ' mi';
          });
          items.sort(function (a, b) { return a.getAttribute('data-d') - b.getAttribute('data-d'); });
          items.forEach(function (li) { ul.appendChild(li); });
          var group = ul.closest('details.group');
          if (group && items.length) {
            var tag = group.querySelector('summary .nearest');
            if (tag) tag.textContent = 'nearest ' + parseFloat(items[0].getAttribute('data-d')).toFixed(1) + ' mi';
            group.setAttribute('data-d', items[0].getAttribute('data-d'));
          }
        });
        // reorder groups inside each tier block by nearest location
        Array.prototype.forEach.call(scope.querySelectorAll('.groups'), function (box) {
          var groups = Array.prototype.slice.call(box.querySelectorAll(':scope > details.group'));
          groups.sort(function (a, b) { return a.getAttribute('data-d') - b.getAttribute('data-d'); });
          groups.forEach(function (g) { box.appendChild(g); });
        });
        btn.textContent = 'Sorted by distance from you';
      }, function () {
        btn.textContent = 'Sort by distance from me';
        alert('Could not get your location. You can allow location access in your browser settings.');
      }, { enableHighAccuracy: false, timeout: 15000, maximumAge: 600000 });
    });
  });

  // ---- compare picker
  var pick = document.getElementById('cmp-go');
  if (pick) {
    pick.addEventListener('click', function () {
      var a = document.getElementById('cmp-a').value, b = document.getElementById('cmp-b').value;
      if (a === b) { alert('Pick two different cities.'); return; }
      var pair = [a, b].sort().join('-vs-');
      location.href = (document.body.getAttribute('data-root') || './') + 'compare/' + pair + '/';
    });
  }
})();
