(() => {
    'use strict';

    // Per-extension console & error forwarder injected at @atDocumentStart
    // inside each extension's isolated WKContentWorld (`prism.ext.<id>`).
    if (window.__prismExtConsoleShimInstalled) {
        return;
    }
    window.__prismExtConsoleShimInstalled = true;

    const HANDLER_NAME = 'prismExtConsole';
    const MAX_MESSAGE_CHARS = 8192;

    function getExtMeta() {
        return {
            extensionId: typeof window.__prismExtId === 'string' ? window.__prismExtId : 'unknown',
            extensionName: typeof window.__prismExtName === 'string' ? window.__prismExtName : 'Extension'
        };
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

    function formatArgs(args) {
        const parts = [];
        for (let i = 0; i < args.length; i++) {
            parts.push(safeSerialize(args[i], 0, new WeakSet()));
        }
        let joined = parts.join(' ');
        if (joined.length > MAX_MESSAGE_CHARS) {
            joined = joined.slice(0, MAX_MESSAGE_CHARS) + '… [truncated]';
        }
        return joined;
    }

    function postEntry(level, message, sourceFile, lineNumber, stackTrace) {
        try {
            const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers[HANDLER_NAME];
            if (!handler || typeof handler.postMessage !== 'function') {
                return;
            }
            const meta = getExtMeta();
            handler.postMessage({
                extensionId: meta.extensionId,
                extensionName: meta.extensionName,
                level: level,
                message: String(message || ''),
                sourceFile: sourceFile ? String(sourceFile) : null,
                lineNumber: typeof lineNumber === 'number' ? lineNumber : null,
                stackTrace: stackTrace ? String(stackTrace).slice(0, 4096) : null,
                pageURL: window.location ? window.location.href : '',
                timestampMs: Date.now()
            });
        } catch (_) {
            // Never throw from logging shim
        }
    }

    const levels = ['log', 'info', 'warn', 'error', 'debug'];
    const originals = {};
    for (const level of levels) {
        const orig = typeof console[level] === 'function' ? console[level].bind(console) : null;
        originals[level] = orig;
        console[level] = function (...args) {
            postEntry(level, formatArgs(args), null, null, null);
            if (orig) {
                return orig(...args);
            }
        };
    }

    const prevOnError = window.onerror;
    window.onerror = function (message, source, lineno, colno, error) {
        const stack = error && error.stack ? error.stack : null;
        const loc = source ? `${source}:${lineno || 0}:${colno || 0}` : null;
        postEntry('error', String(message || 'Uncaught Error'), loc, lineno, stack);
        if (typeof prevOnError === 'function') {
            return prevOnError.apply(this, arguments);
        }
        return false;
    };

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
        postEntry('error', msg, null, null, stack);
    });
})();
