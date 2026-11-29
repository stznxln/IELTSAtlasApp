/* IELTS Atlas — mobile adapter (injected at runtime by the iOS shell).
 *
 * Dependency-free ES6. Injected at document end into every page of the
 * upstream site (forMainFrameOnly=false). It only adds helper elements
 * (backdrop, floating "题目" button, a header inside #right, toasts) and
 * wires gestures; it never re-parents or clones page content, so all
 * original behaviour (answers, drag-drop, submit, scoring, highlights)
 * keeps working.
 *
 * Verified against upstream v0.6.3.2
 * (assets/generated/reading-exams/reading-practice-unified.html):
 *   reading page has #left (passage) and #right (questions) panes,
 *   #question-groups and #results inside #right,
 *   #submit-btn in the footer .practice-nav,
 *   dark mode is body.dark-mode.
 */
(function () {
    'use strict';

    if (window.__ieltsMobileInstalled) return;
    window.__ieltsMobileInstalled = true;

    var isReading = !!document.getElementById('left') &&
        !!document.getElementById('right');

    if (isReading) {
        document.body.classList.add('ielts-mobile');
        initReading();
    } else {
        document.body.classList.add('ielts-mobile-home');
    }

    function initReading() {
        var body = document.body;
        var left = document.getElementById('left');
        var right = document.getElementById('right');
        var results = document.getElementById('results');
        var toastTimer = null;
        var toastEl = null;

        /* ---------- toast ---------- */
        function showToast(text, ms) {
            if (!toastEl) {
                toastEl = document.createElement('div');
                toastEl.className = 'ielts-toast';
                toastEl.setAttribute('role', 'status');
                body.appendChild(toastEl);
            }
            toastEl.textContent = text;
            toastEl.style.display = 'block';
            if (toastTimer) clearTimeout(toastTimer);
            toastTimer = setTimeout(function () {
                if (toastEl) toastEl.style.display = 'none';
            }, ms || 4000);
        }

        /* ---------- open / close ---------- */
        function openQuestions() { body.classList.add('ielts-q-open'); }
        function closeQuestions() { body.classList.remove('ielts-q-open'); }
        function toggleQuestions() { body.classList.toggle('ielts-q-open'); }

        /* ---------- backdrop (tap outside the panel closes it) ---------- */
        var backdrop = document.createElement('div');
        backdrop.id = 'ielts-q-backdrop';
        backdrop.addEventListener('click', closeQuestions);
        body.appendChild(backdrop);

        /* ---------- header inside #right: title + submit + close ---------- */
        var header = document.createElement('div');
        header.className = 'ielts-q-header';

        var title = document.createElement('span');
        title.className = 'ielts-q-title';
        title.textContent = '题目';
        header.appendChild(title);

        var spacer = document.createElement('span');
        spacer.className = 'ielts-q-spacer';
        header.appendChild(spacer);

        var submitBtn = document.createElement('button');
        submitBtn.type = 'button';
        submitBtn.className = 'ielts-q-submit';
        submitBtn.textContent = '提交';
        submitBtn.addEventListener('click', function () {
            var real = document.getElementById('submit-btn');
            if (real) {
                real.click();
            } else {
                showToast('提交按钮不可用', 2500);
            }
        });
        header.appendChild(submitBtn);

        var closeBtn = document.createElement('button');
        closeBtn.type = 'button';
        closeBtn.className = 'ielts-q-close';
        closeBtn.textContent = '✕';
        closeBtn.setAttribute('aria-label', '关闭题目');
        closeBtn.addEventListener('click', closeQuestions);
        header.appendChild(closeBtn);

        right.insertBefore(header, right.firstChild);

        /* ---------- floating "题目" button (draggable; tap toggles) ---------- */
        var fab = document.createElement('button');
        fab.id = 'ielts-qfab';
        fab.type = 'button';
        fab.textContent = '题目';
        fab.setAttribute('aria-label', '打开题目');
        body.appendChild(fab);

        var drag = null; // {x, y, startX, startY, moved, pointerId}

        function onDragStart(clientX, clientY, pointerId) {
            var rect = fab.getBoundingClientRect();
            drag = {
                startX: clientX, startY: clientY,
                offsetX: clientX - rect.left, offsetY: clientY - rect.top,
                moved: 0, pointerId: pointerId
            };
        }

        function onDragMove(clientX, clientY) {
            if (!drag) return;
            var dx = clientX - drag.startX;
            var dy = clientY - drag.startY;
            drag.moved = Math.max(drag.moved, Math.abs(dx) + Math.abs(dy));
            if (drag.moved > 10) {
                var x = Math.min(Math.max(8, clientX - drag.offsetX),
                    window.innerWidth - fab.offsetWidth - 8);
                var y = Math.min(Math.max(8, clientY - drag.offsetY),
                    window.innerHeight - fab.offsetHeight - 8);
                fab.style.left = x + 'px';
                fab.style.top = y + 'px';
                fab.style.right = 'auto';
            }
        }

        function onDragEnd() {
            if (!drag) return;
            var wasTap = drag.moved < 10;
            drag = null;
            if (wasTap) toggleQuestions();
        }

        if (window.PointerEvent) {
            fab.addEventListener('pointerdown', function (e) {
                e.preventDefault();
                try { fab.setPointerCapture(e.pointerId); } catch (_) { /* noop */ }
                onDragStart(e.clientX, e.clientY, e.pointerId);
            });
            fab.addEventListener('pointermove', function (e) {
                if (drag && e.pointerId === drag.pointerId) onDragMove(e.clientX, e.clientY);
            });
            fab.addEventListener('pointerup', function (e) {
                if (drag && e.pointerId === drag.pointerId) onDragEnd();
            });
            fab.addEventListener('pointercancel', function () { drag = null; });
        } else {
            // Fallback for engines without Pointer Events.
            fab.addEventListener('touchstart', function (e) {
                var t = e.touches[0];
                onDragStart(t.clientX, t.clientY, null);
            }, { passive: true });
            fab.addEventListener('touchmove', function (e) {
                var t = e.touches[0];
                onDragMove(t.clientX, t.clientY);
                if (drag && drag.moved > 10) e.preventDefault();
            }, { passive: false });
            fab.addEventListener('touchend', onDragEnd);
        }
        // Keyboard / assistive-technology access (pointer handling above
        // consumes the tap, so this only fires for keyboard activation).
        fab.addEventListener('keydown', function (e) {
            if (e.key === 'Enter' || e.key === ' ') {
                e.preventDefault();
                toggleQuestions();
            }
        });

        /* ---------- swipe gestures ---------- */
        function gestureTargetIsInteractive(target) {
            if (!target || !target.closest) return true;
            return !!target.closest(
                'input, select, textarea, button, a, [draggable], .dropzone');
        }

        function addSwipe(el, direction, action) {
            // direction: 'left' opens, 'right' closes.
            var start = null;
            el.addEventListener('touchstart', function (e) {
                if (window.getSelection().toString()) { start = null; return; }
                if (gestureTargetIsInteractive(e.target)) { start = null; return; }
                var t = e.touches[0];
                start = { x: t.clientX, y: t.clientY, time: Date.now() };
            }, { passive: true });
            el.addEventListener('touchend', function (e) {
                if (!start) return;
                var t = e.changedTouches[0];
                var dx = t.clientX - start.x;
                var dy = t.clientY - start.y;
                var dt = Date.now() - start.time;
                start = null;
                if (dt > 600 || Math.abs(dy) > 50) return;
                if (direction === 'left' && dx < -70) action();
                if (direction === 'right' && dx > 70) action();
            }, { passive: true });
        }

        addSwipe(left, 'left', openQuestions);
        addSwipe(right, 'right', closeQuestions);

        /* ---------- auto-open when results appear (after submit) ---------- */
        if (results && window.MutationObserver) {
            var hadResults = results.textContent.trim().length > 0 ||
                results.childElementCount > 0;
            var observer = new MutationObserver(function () {
                var has = results.textContent.trim().length > 0 ||
                    results.childElementCount > 0;
                if (has && !hadResults) {
                    openQuestions();
                    try {
                        results.scrollIntoView({ behavior: 'smooth', block: 'start' });
                    } catch (_) {
                        results.scrollIntoView();
                    }
                }
                hadResults = has;
            });
            observer.observe(results, { childList: true, subtree: true });
        }

        /* ---------- first-visit hint (once per tab session) ---------- */
        try {
            if (!sessionStorage.getItem('ielts-mobile-hint')) {
                showToast('左滑或点「题目」查看题目，做完点提交', 4000);
                sessionStorage.setItem('ielts-mobile-hint', '1');
            }
        } catch (_) { /* sessionStorage unavailable; skip the hint */ }

        /* ---------- API for the native shell ---------- */
        window.__ieltsMobile = {
            openQuestions: openQuestions,
            closeQuestions: closeQuestions,
            toggleQuestions: toggleQuestions
        };
    }
})();
