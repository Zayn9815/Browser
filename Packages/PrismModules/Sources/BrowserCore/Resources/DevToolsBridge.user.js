(() => {
    'use strict';

    // PrismDM Mobile DevTools Bridge (@atDocumentStart in .page world)
    // Provides console forwarding, fetch/XHR interception (64 KB preview cap),
    // tap-to-inspect DOM Element Picker overlay, and storage inspection helpers.
    if (window.__prismDevToolsBridgeInstalled) {
        return;
    }
    window.__prismDevToolsBridgeInstalled = true;

    const MAX_PREVIEW_BYTES = 65536; // 64 KB cap
    const MAX_CONSOLE_CHARS = 8192;

    function getHandler(name) {
        try {
            const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers[name];
            return h && typeof h.postMessage === 'function' ? h : null;
        } catch (_) {
            return null;
        }
    }

    function capText(str, maxLen) {
        if (typeof str !== 'string') return '';
        if (str.length <= maxLen) return str;
        return str.slice(0, maxLen) + '\n… [truncated at 64 KB]';
    }

    function safeSerialize(value, depth, seen) {
        if (depth > 3) return '[MaxDepth]';
        if (value === null) return 'null';
        if (value === undefined) return 'undefined';

        const t = typeof value;
        if (t === 'string') return value;
        if (t === 'number' || t === 'boolean' || t === 'bigint') return String(value);
        if (t === 'symbol') return value.toString();
        if (t === 'function') return `[Function ${value.name || 'anonymous'}]`;

        if (value instanceof Error) {
            return `${value.name}: ${value.message}${value.stack ? '\n' + value.stack : ''}`;
        }

        if (typeof Element !== 'undefined' && value instanceof Element) {
            const id = value.id ? `#${value.id}` : '';
            const cls = typeof value.className === 'string' && value.className.trim()
                ? '.' + value.className.trim().split(/\s+/).slice(0, 3).join('.')
                : '';
            return `<${value.tagName.toLowerCase()}${id}${cls}>`;
        }

        if (t === 'object') {
            if (seen.has(value)) return '[Circular]';
            seen.add(value);
            try {
                if (Array.isArray(value)) {
                    const items = value.slice(0, 25).map((v) => safeSerialize(v, depth + 1, seen));
                    if (value.length > 25) items.push(`...(${value.length - 25} more)`);
                    return `[${items.join(', ')}]`;
                }
                const keys = Object.keys(value).slice(0, 25);
                const pairs = keys.map((k) => `${k}: ${safeSerialize(value[k], depth + 1, seen)}`);
                if (Object.keys(value).length > 25) pairs.push('...');
                return `{${pairs.join(', ')}}`;
            } catch (_) {
                return '[Unserializable Object]';
            }
        }
        return String(value);
    }

    // -------------------------------------------------------------------------
    // 1. Page Console & Error Forwarding
    // -------------------------------------------------------------------------
    function postConsole(level, message, stackTrace) {
        const handler = getHandler('prismDevToolsConsole');
        if (!handler) return;
        try {
            handler.postMessage({
                level: level,
                message: String(message || '').slice(0, MAX_CONSOLE_CHARS),
                stackTrace: stackTrace ? String(stackTrace).slice(0, 4096) : null,
                pageURL: window.location ? window.location.href : '',
                timestampMs: Date.now()
            });
        } catch (_) {}
    }

    const consoleLevels = ['log', 'info', 'warn', 'error', 'debug'];
    for (const level of consoleLevels) {
        const orig = typeof console[level] === 'function' ? console[level].bind(console) : null;
        console[level] = function (...args) {
            const formatted = args.map((a) => safeSerialize(a, 0, new WeakSet())).join(' ');
            postConsole(level, formatted, null);
            if (orig) return orig(...args);
        };
    }

    const origClear = typeof console.clear === 'function' ? console.clear.bind(console) : null;
    console.clear = function () {
        postConsole('clear', '', null);
        if (origClear) return origClear();
    };

    window.addEventListener('error', function (event) {
        const err = event && event.error;
        const msg = event && event.message ? event.message : 'Uncaught Error';
        const loc = event && event.filename ? ` (${event.filename}:${event.lineno || 0}:${event.colno || 0})` : '';
        postConsole('error', msg + loc, err && err.stack ? err.stack : null);
    });

    window.addEventListener('unhandledrejection', function (event) {
        const reason = event ? event.reason : undefined;
        let msg = 'Unhandled Promise Rejection: ';
        let stack = null;
        if (reason instanceof Error) {
            msg += `${reason.name}: ${reason.message}`;
            stack = reason.stack || null;
        } else {
            msg += safeSerialize(reason, 0, new WeakSet());
        }
        postConsole('error', msg, stack);
    });

    // -------------------------------------------------------------------------
    // 2. Network Interceptor (fetch + XMLHttpRequest, 64 KB preview cap)
    // -------------------------------------------------------------------------
    let nextRequestSeq = 1;
    function postNetwork(payload) {
        const handler = getHandler('prismDevToolsNetwork');
        if (!handler) return;
        try {
            handler.postMessage(payload);
        } catch (_) {}
    }

    function normalizeHeaders(headersInit) {
        const out = {};
        if (!headersInit) return out;
        try {
            if (typeof Headers !== 'undefined' && headersInit instanceof Headers) {
                headersInit.forEach((v, k) => { out[String(k)] = String(v); });
            } else if (Array.isArray(headersInit)) {
                for (const pair of headersInit) {
                    if (Array.isArray(pair) && pair.length >= 2) {
                        out[String(pair[0])] = String(pair[1]);
                    }
                }
            } else if (typeof headersInit === 'object') {
                for (const k of Object.keys(headersInit)) {
                    out[String(k)] = String(headersInit[k]);
                }
            }
        } catch (_) {}
        return out;
    }

    if (typeof window.fetch === 'function') {
        const origFetch = window.fetch.bind(window);
        window.fetch = async function (input, init) {
            const reqId = `fetch-${nextRequestSeq++}`;
            const startMs = Date.now();
            let urlStr = '';
            let method = 'GET';
            let reqHeaders = {};

            try {
                if (typeof Request !== 'undefined' && input instanceof Request) {
                    urlStr = input.url || '';
                    method = (init && init.method) || input.method || 'GET';
                    reqHeaders = normalizeHeaders((init && init.headers) || input.headers);
                } else {
                    urlStr = String(input || '');
                    method = (init && init.method) || 'GET';
                    reqHeaders = normalizeHeaders(init && init.headers);
                }
            } catch (_) {}

            postNetwork({
                phase: 'start',
                requestId: reqId,
                transport: 'fetch',
                method: String(method).toUpperCase(),
                url: urlStr,
                requestHeaders: reqHeaders,
                timestampMs: startMs
            });

            try {
                const response = await origFetch(input, init);
                const durationMs = Math.max(0, Date.now() - startMs);
                const resHeaders = normalizeHeaders(response.headers);
                const mimeType = response.headers ? (response.headers.get('content-type') || '') : '';
                let preview = '';
                let byteSize = 0;

                try {
                    const cloned = response.clone();
                    const text = await cloned.text();
                    byteSize = text.length;
                    preview = capText(text, MAX_PREVIEW_BYTES);
                } catch (_) {
                    preview = '[Body unavailable or opaque]';
                }

                postNetwork({
                    phase: 'end',
                    requestId: reqId,
                    transport: 'fetch',
                    method: String(method).toUpperCase(),
                    url: response.url || urlStr,
                    statusCode: response.status,
                    mimeType: mimeType,
                    durationMs: durationMs,
                    requestHeaders: reqHeaders,
                    responseHeaders: resHeaders,
                    responsePreview: preview,
                    responseSizeBytes: byteSize,
                    isFailed: !response.ok,
                    timestampMs: Date.now()
                });

                return response;
            } catch (err) {
                const durationMs = Math.max(0, Date.now() - startMs);
                postNetwork({
                    phase: 'error',
                    requestId: reqId,
                    transport: 'fetch',
                    method: String(method).toUpperCase(),
                    url: urlStr,
                    statusCode: 0,
                    mimeType: '',
                    durationMs: durationMs,
                    requestHeaders: reqHeaders,
                    responseHeaders: {},
                    responsePreview: err && err.message ? err.message : 'Network error',
                    responseSizeBytes: 0,
                    isFailed: true,
                    timestampMs: Date.now()
                });
                throw err;
            }
        };
    }

    if (typeof XMLHttpRequest !== 'undefined') {
        const origOpen = XMLHttpRequest.prototype.open;
        const origSend = XMLHttpRequest.prototype.send;
        const origSetHeader = XMLHttpRequest.prototype.setRequestHeader;

        XMLHttpRequest.prototype.open = function (method, url) {
            this.__prismDevMeta = {
                requestId: `xhr-${nextRequestSeq++}`,
                method: String(method || 'GET').toUpperCase(),
                url: String(url || ''),
                requestHeaders: {},
                startMs: 0
            };
            return origOpen.apply(this, arguments);
        };

        XMLHttpRequest.prototype.setRequestHeader = function (header, value) {
            if (this.__prismDevMeta && header) {
                this.__prismDevMeta.requestHeaders[String(header)] = String(value);
            }
            return origSetHeader.apply(this, arguments);
        };

        XMLHttpRequest.prototype.send = function () {
            const meta = this.__prismDevMeta;
            if (meta) {
                meta.startMs = Date.now();
                postNetwork({
                    phase: 'start',
                    requestId: meta.requestId,
                    transport: 'xhr',
                    method: meta.method,
                    url: meta.url,
                    requestHeaders: meta.requestHeaders,
                    timestampMs: meta.startMs
                });

                this.addEventListener('loadend', () => {
                    const durationMs = Math.max(0, Date.now() - meta.startMs);
                    const rawHeaders = typeof this.getAllResponseHeaders === 'function' ? (this.getAllResponseHeaders() || '') : '';
                    const resHeaders = {};
                    for (const line of rawHeaders.split(/\r?\n/)) {
                        const idx = line.indexOf(':');
                        if (idx > 0) {
                            resHeaders[line.slice(0, idx).trim()] = line.slice(idx + 1).trim();
                        }
                    }
                    let preview = '';
                    let byteSize = 0;
                    try {
                        if (this.responseType === '' || this.responseType === 'text') {
                            const txt = this.responseText || '';
                            byteSize = txt.length;
                            preview = capText(txt, MAX_PREVIEW_BYTES);
                        } else {
                            preview = `[Binary responseType=${this.responseType}]`;
                        }
                    } catch (_) {
                        preview = '[Response unavailable]';
                    }

                    postNetwork({
                        phase: 'end',
                        requestId: meta.requestId,
                        transport: 'xhr',
                        method: meta.method,
                        url: this.responseURL || meta.url,
                        statusCode: this.status || 0,
                        mimeType: resHeaders['content-type'] || resHeaders['Content-Type'] || '',
                        durationMs: durationMs,
                        requestHeaders: meta.requestHeaders,
                        responseHeaders: resHeaders,
                        responsePreview: preview,
                        responseSizeBytes: byteSize,
                        isFailed: this.status === 0 || this.status >= 400,
                        timestampMs: Date.now()
                    });
                });
            }
            return origSend.apply(this, arguments);
        };
    }

    // -------------------------------------------------------------------------
    // 3. Tap-to-Inspect DOM Element Picker & Inspector Helpers
    // -------------------------------------------------------------------------
    let pickerActive = false;
    let overlayEl = null;
    let badgeEl = null;

    function buildSelector(el) {
        if (!el || el.nodeType !== 1) return '';
        if (el.id) return `#${CSS && CSS.escape ? CSS.escape(el.id) : el.id}`;
        const parts = [];
        let cur = el;
        let guard = 0;
        while (cur && cur.nodeType === 1 && guard++ < 6) {
            let part = cur.tagName.toLowerCase();
            if (cur.id) {
                part = `#${CSS && CSS.escape ? CSS.escape(cur.id) : cur.id}`;
                parts.unshift(part);
                break;
            }
            const cls = typeof cur.className === 'string' ? cur.className.trim().split(/\s+/).filter(Boolean).slice(0, 2) : [];
            if (cls.length > 0) {
                part += '.' + cls.join('.');
            } else if (cur.parentElement) {
                const siblings = Array.from(cur.parentElement.children).filter((s) => s.tagName === cur.tagName);
                if (siblings.length > 1) {
                    part += `:nth-of-type(${siblings.indexOf(cur) + 1})`;
                }
            }
            parts.unshift(part);
            cur = cur.parentElement;
        }
        return parts.join(' > ');
    }

    function describeElement(el) {
        if (!el || el.nodeType !== 1) return null;
        const rect = el.getBoundingClientRect();
        const cs = window.getComputedStyle(el);
        const attrs = {};
        if (el.attributes) {
            for (let i = 0; i < Math.min(el.attributes.length, 20); i++) {
                const a = el.attributes[i];
                attrs[a.name] = a.value;
            }
        }
        const computedStyles = {
            display: cs.display,
            position: cs.position,
            width: cs.width,
            height: cs.height,
            color: cs.color,
            backgroundColor: cs.backgroundColor,
            fontSize: cs.fontSize,
            fontFamily: cs.fontFamily,
            margin: cs.margin,
            padding: cs.padding
        };
        return {
            selector: buildSelector(el),
            tagName: el.tagName.toLowerCase(),
            idAttribute: el.id || '',
            classList: typeof el.className === 'string' ? el.className.trim().split(/\s+/).filter(Boolean) : [],
            attributes: attrs,
            textPreview: (el.innerText || el.textContent || '').trim().slice(0, 500),
            outerHTMLPreview: (el.outerHTML || '').slice(0, 4096),
            boundingRect: {
                x: Math.round(rect.left),
                y: Math.round(rect.top),
                width: Math.round(rect.width),
                height: Math.round(rect.height)
            },
            computedStyles: computedStyles
        };
    }

    function ensureOverlay() {
        if (!overlayEl) {
            overlayEl = document.createElement('div');
            overlayEl.id = '__prism_devtools_picker_overlay';
            overlayEl.style.cssText = 'position:fixed;pointer-events:none;z-index:2147483646;border:2px solid #FF3B5C;background:rgba(255,59,92,0.16);border-radius:4px;transition:all 80ms ease-out;display:none;';
            badgeEl = document.createElement('div');
            badgeEl.style.cssText = 'position:absolute;left:0;top:-22px;background:#FF3B5C;color:#fff;font:600 11px/16px ui-monospace,SFMono-Regular,Menlo,monospace;padding:2px 6px;border-radius:4px;white-space:nowrap;max-width:260px;overflow:hidden;text-overflow:ellipsis;';
            overlayEl.appendChild(badgeEl);
            (document.body || document.documentElement).appendChild(overlayEl);
        }
    }

    function highlightElement(el) {
        if (!el || !overlayEl) return;
        const rect = el.getBoundingClientRect();
        overlayEl.style.display = 'block';
        overlayEl.style.left = `${rect.left}px`;
        overlayEl.style.top = `${rect.top}px`;
        overlayEl.style.width = `${rect.width}px`;
        overlayEl.style.height = `${rect.height}px`;
        if (badgeEl) {
            const id = el.id ? `#${el.id}` : '';
            badgeEl.textContent = `${el.tagName.toLowerCase()}${id} (${Math.round(rect.width)}×${Math.round(rect.height)})`;
        }
    }

    function onPickerEvent(event) {
        if (!pickerActive) return;
        event.preventDefault();
        event.stopPropagation();
        const touch = event.changedTouches && event.changedTouches[0];
        const x = touch ? touch.clientX : event.clientX;
        const y = touch ? touch.clientY : event.clientY;
        if (typeof x !== 'number' || typeof y !== 'number') return;

        if (overlayEl) overlayEl.style.display = 'none';
        const target = document.elementFromPoint(x, y);
        if (target) {
            highlightElement(target);
            if (event.type === 'click' || event.type === 'touchend') {
                const info = describeElement(target);
                const handler = getHandler('prismDevToolsElement');
                if (handler && info) {
                    handler.postMessage(info);
                }
                stopPicker();
            }
        }
    }

    function startPicker() {
        if (pickerActive) return;
        pickerActive = true;
        ensureOverlay();
        document.addEventListener('touchmove', onPickerEvent, true);
        document.addEventListener('touchend', onPickerEvent, true);
        document.addEventListener('click', onPickerEvent, true);
    }

    function stopPicker() {
        if (!pickerActive) return;
        pickerActive = false;
        document.removeEventListener('touchmove', onPickerEvent, true);
        document.removeEventListener('touchend', onPickerEvent, true);
        document.removeEventListener('click', onPickerEvent, true);
        if (overlayEl) {
            overlayEl.style.display = 'none';
        }
    }

    // -------------------------------------------------------------------------
    // 4. Storage Helpers & Public Bridge API
    // -------------------------------------------------------------------------
    function readStorageArea(storage) {
        const items = [];
        try {
            for (let i = 0; i < storage.length; i++) {
                const k = storage.key(i);
                if (k !== null) {
                    items.push({ key: k, value: String(storage.getItem(k) || '') });
                }
            }
        } catch (_) {}
        return items;
    }

    window.__prismDevTools = {
        startPicker: startPicker,
        stopPicker: stopPicker,
        inspectSelector: function (selector) {
            try {
                const el = document.querySelector(selector);
                return describeElement(el);
            } catch (_) {
                return null;
            }
        },
        getStorageSnapshot: function () {
            return {
                localStorage: readStorageArea(window.localStorage),
                sessionStorage: readStorageArea(window.sessionStorage)
            };
        },
        setStorageItem: function (area, key, value) {
            const target = area === 'sessionStorage' ? window.sessionStorage : window.localStorage;
            target.setItem(String(key), String(value));
            return true;
        },
        removeStorageItem: function (area, key) {
            const target = area === 'sessionStorage' ? window.sessionStorage : window.localStorage;
            target.removeItem(String(key));
            return true;
        },
        clearStorage: function (area) {
            const target = area === 'sessionStorage' ? window.sessionStorage : window.localStorage;
            target.clear();
            return true;
        }
    };
})();
