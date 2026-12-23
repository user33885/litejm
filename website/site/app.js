(function () {
  'use strict';

  var shaMap = {
    android_arm64: '96d9ff3601a8867308142af19141cf294842179bdd0e36d0c2895445e89d1fe5',
    android_universal: 'ad726dcd964ff41098073006da8e08c20c1c578f92965c53be901056169e776a',
    windows_setup: '68154db9d11fe3cd75d5fe4fd87d777fbb6f6b3cb5eda7c73cbf1321e2c74872',
    windows_portable: 'f1808f32d78c8178021fabf5778e9dc2db0c1a64bdb12142b4a45c7f6591a4b9',
    ios_unsigned: '1576036bce2cd5827d7565426c2a08f55353f6fe957721a234da5e17aafdc069',
    ohos_unsigned: '5e4fc27128067925fdf39296ddc4f30e3c8095ebc42662fb7d468772d3e79ad0'
  };

  var shaLabels = {
    android_arm64: 'Android arm64',
    android_universal: 'Android 通用版',
    windows_setup: 'Windows 安装版',
    windows_portable: 'Windows 便携版',
    ios_unsigned: 'iOS IPA',
    ohos_unsigned: '鸿蒙 HAP'
  };

  var latestManifest = null;
  var toastTimer = null;

  function formatMb(bytes) {
    if (!bytes || typeof bytes !== 'number' || bytes <= 0) return '';
    return (bytes / (1024 * 1024)).toFixed(1) + ' MB';
  }

  function showToast(msg) {
    var el = document.getElementById('toast');
    if (!el) return;
    el.textContent = msg;
    el.hidden = false;
    if (toastTimer) clearTimeout(toastTimer);
    toastTimer = setTimeout(function () {
      el.hidden = true;
    }, 2200);
  }

  function copyText(text, label) {
    if (!text) return;
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(function () {
        showToast('已复制 ' + label + ' SHA-256');
      }).catch(function () {
        fallbackCopy(text, label);
      });
    } else {
      fallbackCopy(text, label);
    }
  }

  function fallbackCopy(text, label) {
    try {
      var ta = document.createElement('textarea');
      ta.value = text;
      ta.setAttribute('readonly', '');
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      document.execCommand('copy');
      document.body.removeChild(ta);
      showToast('已复制 ' + label + ' SHA-256');
    } catch (_) {
      showToast('请手动展开下方校验表复制');
    }
  }

  function initThemeToggle() {
    var btn = document.getElementById('theme-toggle');
    if (!btn) return;
    btn.addEventListener('click', function () {
      var cur = document.documentElement.getAttribute('data-theme') === 'dark' ? 'dark' : 'light';
      var next = cur === 'light' ? 'dark' : 'light';
      document.documentElement.setAttribute('data-theme', next);
      var meta = document.querySelector('meta[name="theme-color"]');
      if (meta) meta.setAttribute('content', next === 'dark' ? '#0C1726' : '#F3F9FF');
      try {
        localStorage.setItem('litejm_sky_theme', next);
      } catch (_) {}
    });
  }

  function detectPlatform() {
    var ua = (navigator.userAgent || '').toLowerCase();
    if (ua.indexOf('openharmony') !== -1 || ua.indexOf('harmonyos') !== -1 || ua.indexOf('arkweb') !== -1) {
      return 'ohos';
    }
    if (ua.indexOf('android') !== -1) return 'android';
    if (/iphone|ipad|ipod/.test(ua) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1)) {
      return 'ios';
    }
    if (ua.indexOf('windows') !== -1) return 'windows';
    return 'android';
  }

  function applySmartCta(manifest) {
    var os = detectPlatform();
    var btn = document.getElementById('smart-download-btn');
    var label = document.getElementById('smart-download-label');
    var hint = document.getElementById('smart-download-hint');
    if (!btn || !label || !hint) return;

    var ver = (manifest && manifest.latestVersion) ? manifest.latestVersion : '1.2.1';
    var dl = (manifest && manifest.downloads) ? manifest.downloads : {};

    var map = {
      android: {
        key: 'android_arm64',
        text: '下载 Android 版',
        file: 'LiteJM-v' + ver + '-android-arm64.apk',
        defaultSize: '21.6 MB'
      },
      windows: {
        key: 'windows_setup',
        text: '下载 Windows 版',
        file: 'LiteJM-v' + ver + '-windows-x64-setup.exe',
        defaultSize: '13.1 MB'
      },
      ios: {
        key: 'ios_unsigned',
        text: '下载 iOS 版',
        file: 'LiteJM-v' + ver + '-ios-unsigned.ipa',
        defaultSize: '12.3 MB'
      },
      ohos: {
        key: 'ohos_unsigned',
        text: '下载鸿蒙 NEXT 版',
        file: 'LiteJM-v' + ver + '-ohos-unsigned.hap',
        defaultSize: '28.7 MB'
      }
    };

    var pick = map[os] || map.android;
    var entry = dl[pick.key];
    var href = (entry && entry.url) ? entry.url : ('https://ota.litejm.top/releases/v' + ver + '/' + pick.file);
    var sizeStr = (entry && entry.size) ? formatMb(entry.size) : pick.defaultSize;

    btn.setAttribute('href', href);
    label.textContent = pick.text;
    hint.textContent = pick.file + ' · ' + sizeStr;

    var cards = document.querySelectorAll('.p-card');
    for (var i = 0; i < cards.length; i++) {
      cards[i].classList.toggle('is-current', cards[i].getAttribute('data-platform') === os);
    }
  }

  function applyManifest(manifest) {
    if (!manifest || !manifest.latestVersion) return;
    latestManifest = manifest;
    var ver = manifest.latestVersion;

    var badges = document.querySelectorAll('[data-version-badge]');
    for (var i = 0; i < badges.length; i++) {
      badges[i].textContent = 'v' + ver;
    }

    var heroVer = document.querySelector('[data-hero-version]');
    if (heroVer) heroVer.textContent = 'v' + ver;

    var clMeta = document.getElementById('changelog-meta');
    if (clMeta) {
      var dt = manifest.publishedAt ? String(manifest.publishedAt).slice(0, 10) : '';
      clMeta.textContent = dt ? ('v' + ver + ' · ' + dt) : ('v' + ver);
    }

    var clList = document.getElementById('changelog-list');
    if (clList && Array.isArray(manifest.changelog) && manifest.changelog.length > 0) {
      while (clList.firstChild) clList.removeChild(clList.firstChild);
      manifest.changelog.forEach(function (item) {
        var li = document.createElement('li');
        li.textContent = String(item);
        clList.appendChild(li);
      });
    }

    var downloads = manifest.downloads || {};
    Object.keys(downloads).forEach(function (key) {
      var info = downloads[key];
      if (!info) return;
      if (info.sha256) shaMap[key] = String(info.sha256).toLowerCase();

      var links = document.querySelectorAll('[data-dl-link="' + key + '"]');
      for (var k = 0; k < links.length; k++) {
        if (info.url) links[k].setAttribute('href', info.url);
      }

      var sizes = document.querySelectorAll('[data-dl-size="' + key + '"]');
      for (var s = 0; s < sizes.length; s++) {
        if (info.size) sizes[s].textContent = formatMb(info.size);
      }

      var fbs = document.querySelectorAll('[data-dl-fallback="' + key + '"]');
      if (Array.isArray(info.fallbackUrls) && info.fallbackUrls.length > 0) {
        for (var f = 0; f < fbs.length; f++) {
          fbs[f].setAttribute('href', info.fallbackUrls[0]);
        }
      }

      var row = document.querySelector('[data-hash-row="' + key + '"]');
      if (row) {
        var fileCode = row.querySelector('td:first-child code');
        if (fileCode && info.url) {
          var parts = info.url.split('/');
          var fname = parts[parts.length - 1];
          if (fname) fileCode.textContent = fname;
        }
        var rowSize = row.querySelector('[data-row-size]');
        if (rowSize && info.size) rowSize.textContent = formatMb(info.size);

        var rowSha = row.querySelector('[data-row-sha]');
        if (rowSha && info.sha256) rowSha.textContent = String(info.sha256).toLowerCase();

        var rowGh = row.querySelector('[data-row-gh]');
        if (rowGh && Array.isArray(info.fallbackUrls)) {
          for (var j = 0; j < info.fallbackUrls.length; j++) {
            if (info.fallbackUrls[j].indexOf('github.com') !== -1) {
              rowGh.setAttribute('href', info.fallbackUrls[j]);
              break;
            }
          }
        }
      }
    });

    applySmartCta(manifest);
  }

  function fetchLiveManifest() {
    fetch('/manifest.json', { headers: { Accept: 'application/json' } })
      .then(function (resp) {
        if (!resp.ok) throw new Error('HTTP ' + resp.status);
        return resp.json();
      })
      .then(applyManifest)
      .catch(function () {});
  }

  function initCopyButtons() {
    var buttons = document.querySelectorAll('[data-copy-sha]');
    for (var i = 0; i < buttons.length; i++) {
      buttons[i].addEventListener('click', function () {
        var key = this.getAttribute('data-copy-sha');
        copyText(shaMap[key] || '', shaLabels[key] || key);
      });
    }
  }

  function initGroupModal() {
    var modal = document.getElementById('group-modal');
    var closeBtn = document.getElementById('close-group-modal');
    var openers = [
      document.getElementById('open-group-nav'),
      document.getElementById('open-group-footer')
    ];
    if (!modal) return;

    function openModal() {
      var qrImg = document.getElementById('group-qr-img');
      if (qrImg && !qrImg.getAttribute('src')) {
        var dataSrc = qrImg.getAttribute('data-src');
        if (dataSrc) qrImg.setAttribute('src', dataSrc);
      }
      modal.hidden = false;
      document.body.style.overflow = 'hidden';
      if (closeBtn) closeBtn.focus();
    }

    function closeModal() {
      modal.hidden = true;
      document.body.style.overflow = '';
    }

    openers.forEach(function (btn) {
      if (btn) btn.addEventListener('click', openModal);
    });
    if (closeBtn) closeBtn.addEventListener('click', closeModal);
    modal.addEventListener('click', function (ev) {
      if (ev.target === modal) closeModal();
    });
    document.addEventListener('keydown', function (ev) {
      if (ev.key === 'Escape' && !modal.hidden) closeModal();
    });
  }

  initThemeToggle();
  applySmartCta(latestManifest);
  initCopyButtons();
  initGroupModal();
  setTimeout(fetchLiveManifest, 120);
})();
