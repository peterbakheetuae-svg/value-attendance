// The web app's browser helpers (window.VaTools), used by Flutter through dart:js_interop. Loaded as a file by index.html:
// the enforced CSP allows no inline script, no eval and no blob: frame — the reason the `printing` package cannot show or
// print a PDF here. pdf.js is this origin's own copy and is fetched only when the first PDF opens.
//
//   VaTools.pdf(el, bytes)              → Promise<pages>  the document inside el: every page, zoom, drawn as it is reached
//   VaTools.printPdf(bytes)             → Promise<pages>  the browser's print dialog on the document's pages
//   VaTools.upload(url, headers, body, onProgress(sent, total)) → Promise<{status, body}>
(function () {
  'use strict';
  var BASE = document.currentScript.src.replace(/[^/]*$/, '');
  var lib = null;
  function pdfjs() {
    if (!lib) {
      lib = import(BASE + 'pdfjs/pdf.min.mjs').then(function (m) {
        m.GlobalWorkerOptions.workerSrc = BASE + 'pdfjs/pdf.worker.min.mjs';
        return m;
      });
      lib.catch(function () { lib = null; }); // a failed download is tried again
    }
    return lib;
  }
  function open(bytes) {
    return pdfjs().then(function (m) {
      // a copy: pdf.js hands the buffer over to its worker, and the app keeps using its own (print, download)
      return m.getDocument({ data: new Uint8Array(bytes), wasmUrl: BASE + 'pdfjs/wasm/', isEvalSupported: false }).promise;
    });
  }
  function draw(page, scale) {
    var vp = page.getViewport({ scale: scale });
    var c = document.createElement('canvas');
    c.width = Math.floor(vp.width); c.height = Math.floor(vp.height);
    return page.render({ canvas: c, viewport: vp }).promise.then(function () { return c; });
  }

  function pdf(el, bytes) {
    el.innerHTML = '';
    var box = document.createElement('div');
    box.className = 'va-pdf';
    box.style.cssText = 'position:absolute;inset:0;overflow:auto;background:#e9ebef;direction:ltr;text-align:center';
    var bar = document.createElement('div');
    bar.style.cssText = 'position:absolute;bottom:14px;left:14px;display:flex;gap:8px;z-index:2';
    if (getComputedStyle(el).position === 'static') el.style.position = 'relative';
    el.appendChild(box); el.appendChild(bar);
    var zoom = 1, slots = [], layout = function () {};
    function button(text, label, by) {
      var b = document.createElement('button');
      b.textContent = text; b.setAttribute('aria-label', label);
      b.style.cssText = 'width:44px;height:44px;border:0;border-radius:22px;background:#1f2937;color:#fff;font-size:22px;cursor:pointer';
      b.onclick = function () { zoom = Math.min(4, Math.max(0.5, zoom * by)); layout(); };
      bar.appendChild(b);
    }
    button('+', 'تكبير', 1.25); button('−', 'تصغير', 0.8);

    return open(bytes).then(function (doc) {
      function show(s) {
        var width = parseFloat(s.el.style.width);
        if (s.drawn === width || s.busy) return;
        s.busy = true;
        doc.getPage(s.n).then(function (page) {
          // sharp on a phone's screen, but never a canvas bigger than Safari accepts (about 16 million dots)
          var dots = width * Math.min(window.devicePixelRatio || 1, 2);
          var scale = Math.min(dots / s.w, Math.sqrt(15e6 / (s.w * s.h)));
          return draw(page, scale);
        }).then(function (c) {
          c.style.cssText = 'width:100%;height:100%;display:block';
          s.el.replaceChildren(c); s.drawn = width; s.busy = false;
          if (parseFloat(s.el.style.width) !== width) show(s); // zoomed meanwhile
        }, function () { s.busy = false; });
      }
      var seen = new IntersectionObserver(function (list) {
        list.forEach(function (e) {
          var s = slots[+e.target.dataset.i];
          s.near = e.isIntersecting;
          if (s.near) show(s);
          else if (!s.busy) { s.el.replaceChildren(); s.drawn = 0; } // far pages give their memory back
        });
      }, { root: box, rootMargin: '150% 0px' });
      layout = function () {
        var fit = Math.min(box.clientWidth - 24, 900);
        slots.forEach(function (s) {
          var w = Math.round(fit * zoom);
          s.el.style.width = w + 'px'; s.el.style.height = Math.round(w * s.h / s.w) + 'px';
          if (s.near) show(s);
        });
      };
      var all = [];
      for (var n = 1; n <= doc.numPages; n++) all.push(doc.getPage(n));
      return Promise.all(all).then(function (pages) {
        pages.forEach(function (p, i) {
          var vp = p.getViewport({ scale: 1 });
          var d = document.createElement('div');
          d.dataset.i = i; d.className = 'va-pdf-page';
          d.style.cssText = 'margin:12px auto;background:#fff;box-shadow:0 1px 6px rgba(0,0,0,.25)';
          slots.push({ el: d, n: i + 1, w: vp.width, h: vp.height, drawn: 0, busy: false, near: false });
          box.appendChild(d);
        });
        layout();
        slots.forEach(function (s) { seen.observe(s.el); });
        new ResizeObserver(function () { layout(); }).observe(box);
        return doc.numPages;
      });
    });
  }

  function printPdf(bytes) {
    return open(bytes).then(function (doc) {
      var pages = [], size = null;
      // one page at a time: a long document never holds all its canvases at once
      function next(n) {
        if (n > doc.numPages) return Promise.resolve();
        return doc.getPage(n).then(function (p) {
          var vp = p.getViewport({ scale: 1 });
          size = size || vp;
          return draw(p, 200 / 72);
        }).then(function (c) {
          return new Promise(function (res) { c.toBlob(function (b) { pages.push(URL.createObjectURL(b)); c.width = c.height = 0; res(); }, 'image/png'); });
        }).then(function () { return next(n + 1); });
      }
      return next(1).then(function () {
        var f = document.createElement('iframe');
        f.setAttribute('aria-hidden', 'true');
        f.style.cssText = 'position:fixed;left:-10000px;top:0;width:1000px;height:1400px;border:0;visibility:hidden';
        f.srcdoc = '<!DOCTYPE html><html><head><style>@page{size:' + size.width + 'pt ' + size.height + 'pt;margin:0}html,body{margin:0}'
          + 'img{display:block;width:100vw;height:100vh;object-fit:contain;break-after:page}img:last-child{break-after:auto}</style></head><body>'
          + pages.map(function (u) { return '<img src="' + u + '">'; }).join('') + '</body></html>';
        return new Promise(function (res, rej) {
          f.onload = function () {
            var w = f.contentWindow, gone = false;
            var cleanup = function () { if (gone) return; gone = true; f.remove(); pages.forEach(function (u) { URL.revokeObjectURL(u); }); };
            w.addEventListener('afterprint', function () { setTimeout(cleanup, 500); });
            setTimeout(cleanup, 10 * 60000);
            try { w.focus(); w.print(); res(doc.numPages); } catch (e) { cleanup(); rej(e); }
          };
          document.body.appendChild(f);
        });
      });
    });
  }

  function upload(url, headers, body, onProgress) {
    return new Promise(function (res, rej) {
      var x = new XMLHttpRequest();
      x.open('POST', url);
      var h = JSON.parse(headers);
      Object.keys(h).forEach(function (k) { x.setRequestHeader(k, h[k]); });
      x.timeout = 5 * 60000;
      x.upload.onprogress = function (e) { if (e.lengthComputable) onProgress(e.loaded, e.total); };
      x.onload = function () { res({ status: x.status, body: x.responseText }); };
      x.onerror = function () { rej(new Error('network')); };
      x.ontimeout = function () { rej(new Error('timeout')); };
      x.send(body);
    });
  }

  window.VaTools = { pdf: pdf, printPdf: printPdf, upload: upload };
})();
