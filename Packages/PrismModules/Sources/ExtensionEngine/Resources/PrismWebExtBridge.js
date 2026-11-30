(function () {
    "use strict";
    if (window.__prismWebExtBridgeLoaded) {
        return;
    }
    window.__prismWebExtBridgeLoaded = true;

    const extId = String(window.__PRISM_EXTENSION_ID__ || "");
    const runtimeListeners = new Set();
    const storageListeners = new Set();
    let menuCommandSeq = 1;

    function invokeNative(action, payload) {
        const handler =
            window.webkit &&
            window.webkit.messageHandlers &&
            window.webkit.messageHandlers.prismExtBridge;
        if (!handler || typeof handler.postMessage !== "function") {
            return Promise.reject(new Error("Prism extension bridge unavailable"));
        }
        return handler.postMessage({
            extensionId: extId,
            action: action,
            payload: payload || {}
        });
    }

    function normalizeResourcePath(path) {
        let clean = String(path || "").replace(/\\/g, "/");
        while (clean.startsWith("./")) {
            clean = clean.slice(2);
        }
        return clean.replace(/^\/+/, "");
    }

    function withCallback(promise, callback) {
        if (typeof callback === "function") {
            promise.then(
                function (result) {
                    chromeAPI.runtime.lastError = undefined;
                    callback(result);
                },
                function (err) {
                    chromeAPI.runtime.lastError = {
                        message: String((err && err.message) || err || "Unknown extension bridge error")
                    };
                    try {
                        callback(undefined);
                    } finally {
                        chromeAPI.runtime.lastError = undefined;
                    }
                }
            );
            return undefined;
        }
        return promise;
    }

    function makeStorageArea(area) {
        return {
            get: function (keys, callback) {
                let normalizedKeys = null;
                let defaults = null;
                if (typeof keys === "function") {
                    callback = keys;
                } else if (typeof keys === "string") {
                    normalizedKeys = [keys];
                } else if (Array.isArray(keys)) {
                    normalizedKeys = keys;
                } else if (keys && typeof keys === "object") {
                    defaults = keys;
                    normalizedKeys = Object.keys(keys);
                }
                return withCallback(
                    invokeNative("storage.get", {
                        area: area,
                        keys: normalizedKeys,
                        defaults: defaults
                    }),
                    callback
                );
            },
            set: function (items, callback) {
                return withCallback(
                    invokeNative("storage.set", { area: area, items: items || {} }).then(function () {
                        return undefined;
                    }),
                    callback
                );
            },
            remove: function (keys, callback) {
                const list = typeof keys === "string" ? [keys] : Array.isArray(keys) ? keys : [];
                return withCallback(
                    invokeNative("storage.remove", { area: area, keys: list }).then(function () {
                        return undefined;
                    }),
                    callback
                );
            },
            clear: function (callback) {
                return withCallback(
                    invokeNative("storage.clear", { area: area }).then(function () {
                        return undefined;
                    }),
                    callback
                );
            },
            getBytesInUse: function (keys, callback) {
                if (typeof keys === "function") {
                    callback = keys;
                    keys = null;
                }
                const list = typeof keys === "string" ? [keys] : Array.isArray(keys) ? keys : null;
                return withCallback(
                    invokeNative("storage.getBytesInUse", { area: area, keys: list }),
                    callback
                );
            }
        };
    }

    const chromeAPI = {
        runtime: {
            id: extId,
            lastError: undefined,
            getURL: function (path) {
                return "prism-ext://" + extId + "/" + normalizeResourcePath(path);
            },
            getManifest: function () {
                const manifest = window.__PRISM_EXTENSION_MANIFEST__;
                if (manifest && typeof manifest === "object") {
                    try {
                        return JSON.parse(JSON.stringify(manifest));
                    } catch (_) {
                        return manifest;
                    }
                }
                return { manifest_version: 3, name: "", version: "1.0.0" };
            },
            getPlatformInfo: function (callback) {
                return withCallback(invokeNative("runtime.getPlatformInfo", {}), callback);
            },
            sendMessage: function () {
                const args = Array.prototype.slice.call(arguments);
                let message = args[0];
                let callback;
                if (typeof args[0] === "string" && args.length >= 2 && typeof args[1] !== "function") {
                    // Called as sendMessage(extensionId, message, [options], [callback])
                    message = args[1];
                    callback = typeof args[2] === "function" ? args[2] : (typeof args[3] === "function" ? args[3] : undefined);
                } else {
                    // Called as sendMessage(message, [options], [callback])
                    callback = typeof args[1] === "function" ? args[1] : (typeof args[2] === "function" ? args[2] : undefined);
                }
                return withCallback(invokeNative("runtime.sendMessage", { message: message }), callback);
            },
            onMessage: {
                addListener: function (fn) {
                    if (typeof fn === "function") runtimeListeners.add(fn);
                },
                removeListener: function (fn) {
                    runtimeListeners.delete(fn);
                },
                hasListener: function (fn) {
                    return runtimeListeners.has(fn);
                }
            }
        },
        storage: {
            local: makeStorageArea("local"),
            sync: makeStorageArea("sync"),
            session: makeStorageArea("session"),
            onChanged: {
                addListener: function (fn) {
                    if (typeof fn === "function") storageListeners.add(fn);
                },
                removeListener: function (fn) {
                    storageListeners.delete(fn);
                },
                hasListener: function (fn) {
                    return storageListeners.has(fn);
                }
            }
        },
        tabs: {
            query: function (queryInfo, callback) {
                if (typeof queryInfo === "function") {
                    callback = queryInfo;
                    queryInfo = {};
                }
                return withCallback(invokeNative("tabs.query", queryInfo || {}), callback);
            },
            getCurrent: function (callback) {
                return withCallback(invokeNative("tabs.getCurrent", {}), callback);
            },
            create: function (createProps, callback) {
                return withCallback(invokeNative("tabs.create", createProps || {}), callback);
            },
            update: function (tabId, updateProps, callback) {
                if (typeof tabId === "object") {
                    callback = updateProps;
                    updateProps = tabId;
                    tabId = null;
                }
                return withCallback(
                    invokeNative("tabs.update", Object.assign({ tabId: tabId }, updateProps || {})),
                    callback
                );
            },
            remove: function (tabIds, callback) {
                const tabId = Array.isArray(tabIds) ? tabIds[0] : tabIds;
                return withCallback(invokeNative("tabs.remove", { tabId: tabId }), callback);
            },
            reload: function (tabId, callback) {
                if (typeof tabId === "function") {
                    callback = tabId;
                    tabId = null;
                }
                return withCallback(invokeNative("tabs.reload", { tabId: tabId }), callback);
            },
            sendMessage: function (tabId, message, optionsOrCallback, maybeCallback) {
                const callback = typeof optionsOrCallback === "function" ? optionsOrCallback : maybeCallback;
                return withCallback(
                    invokeNative("tabs.sendMessage", { tabId: tabId, message: message }),
                    callback
                );
            }
        },
        scripting: {
            executeScript: function (injection, callback) {
                const opts = injection || {};
                const target = opts.target || {};
                let code = "";
                if (typeof opts.func === "function") {
                    const serializedArgs = Array.isArray(opts.args) ? JSON.stringify(opts.args) : "[]";
                    code = "(" + opts.func.toString() + ").apply(null, " + serializedArgs + ")";
                } else if (typeof opts.code === "string") {
                    code = opts.code;
                }
                const payload = {
                    tabId: target.tabId,
                    code: code,
                    world: typeof opts.world === "string" ? opts.world : "ISOLATED"
                };
                if (Array.isArray(opts.files) && opts.files.length > 0) {
                    payload.files = opts.files;
                }
                return withCallback(
                    invokeNative("scripting.executeScript", payload),
                    callback
                );
            },
            insertCSS: function (injection, callback) {
                const opts = injection || {};
                const target = opts.target || {};
                const payload = {
                    tabId: target.tabId,
                    css: String(opts.css || "")
                };
                if (Array.isArray(opts.files) && opts.files.length > 0) {
                    payload.files = opts.files;
                }
                return withCallback(
                    invokeNative("scripting.insertCSS", payload),
                    callback
                );
            },
            removeCSS: function (injection, callback) {
                const opts = injection || {};
                const target = opts.target || {};
                const payload = {
                    tabId: target.tabId,
                    css: String(opts.css || "")
                };
                if (Array.isArray(opts.files) && opts.files.length > 0) {
                    payload.files = opts.files;
                }
                return withCallback(
                    invokeNative("scripting.removeCSS", payload),
                    callback
                );
            }
        },
        i18n: {
            getUILanguage: function () {
                return navigator.language || "en";
            },
            getMessage: function (messageName) {
                return String(messageName || "");
            }
        }
    };

    window.__prismDispatchRuntimeMessage = function (message) {
        const sender = {
            id: extId,
            url: String((window.location && window.location.href) || "")
        };
        return new Promise(function (resolve) {
            let settled = false;
            let pendingAsync = 0;

            function finish(val) {
                if (!settled) {
                    settled = true;
                    resolve(val);
                }
            }

            if (runtimeListeners.size === 0) {
                finish(undefined);
                return;
            }

            runtimeListeners.forEach(function (fn) {
                if (settled) return;
                let responded = false;
                try {
                    const res = fn(message, sender, function (reply) {
                        responded = true;
                        finish(reply);
                    });
                    if (res && typeof res.then === "function") {
                        pendingAsync += 1;
                        res.then(
                            function (val) {
                                finish(val);
                            },
                            function () {
                                pendingAsync -= 1;
                                if (pendingAsync <= 0) finish(undefined);
                            }
                        );
                    } else if (res === true && !responded) {
                        pendingAsync += 1;
                        setTimeout(function () {
                            pendingAsync -= 1;
                            if (pendingAsync <= 0) finish(undefined);
                        }, 5000);
                    } else if (res !== undefined && res !== false && !responded) {
                        finish(res);
                    }
                } catch (_) {}
            });

            if (!settled && pendingAsync === 0) {
                finish(undefined);
            }
        });
    };

    window.__prismDispatchStorageChanged = function (changes, areaName) {
        storageListeners.forEach(function (fn) {
            try {
                fn(changes, areaName);
            } catch (_) {}
        });
    };

    window.chrome = chromeAPI;
    window.browser = chromeAPI;
    window.unsafeWindow = window;

    // GreaseMonkey / Tampermonkey GM_* APIs
    const gmInfo = window.__PRISM_GM_INFO__ || {
        scriptHandler: "PrismDM",
        version: "1.0.0",
        script: {
            name: (window.__PRISM_EXTENSION_MANIFEST__ && window.__PRISM_EXTENSION_MANIFEST__.name) || "",
            version: (window.__PRISM_EXTENSION_MANIFEST__ && window.__PRISM_EXTENSION_MANIFEST__.version) || "1.0.0"
        }
    };
    window.GM_info = gmInfo;

    window.GM_getValue = function (key, defaultValue) {
        return invokeNative("gm.getValue", { key: String(key) }).then(function (res) {
            return res && res.found ? res.value : defaultValue;
        });
    };
    window.GM_setValue = function (key, value) {
        return invokeNative("gm.setValue", { key: String(key), value: value });
    };
    window.GM_deleteValue = function (key) {
        return invokeNative("gm.deleteValue", { key: String(key) });
    };
    window.GM_listValues = function () {
        return invokeNative("gm.listValues", {});
    };
    window.GM_getResourceText = function (name) {
        return invokeNative("gm.getResourceText", { name: String(name) });
    };
    window.GM_getResourceURL = function (name) {
        return invokeNative("gm.getResourceURL", { name: String(name) });
    };
    window.GM_openInTab = function (url, options) {
        const active = typeof options === "boolean" ? !options : (options && options.active !== false);
        return invokeNative("gm.openInTab", { url: String(url), active: active });
    };
    window.GM_setClipboard = function (text) {
        return invokeNative("gm.setClipboard", { text: String(text || "") });
    };
    window.GM_log = function () {
        try {
            console.log.apply(console, arguments);
        } catch (_) {}
    };
    window.GM_registerMenuCommand = function () {
        return menuCommandSeq++;
    };
    window.GM_unregisterMenuCommand = function () {};
    window.GM_addStyle = function (css) {
        const style = document.createElement("style");
        style.textContent = String(css || "");
        const target = document.head || document.documentElement;
        if (target) {
            target.appendChild(style);
        } else {
            const attach = function () {
                const root = document.head || document.documentElement;
                if (root && !style.parentNode) {
                    root.appendChild(style);
                    return true;
                }
                return false;
            };
            if (typeof MutationObserver === "function") {
                const observer = new MutationObserver(function () {
                    if (attach()) observer.disconnect();
                });
                observer.observe(document, { childList: true, subtree: true });
            }
            document.addEventListener("DOMContentLoaded", attach, { once: true });
        }
        return style;
    };
    window.GM_xmlhttpRequest = function (details) {
        const opts = details || {};
        invokeNative("gm.xmlHttpRequest", {
            url: String(opts.url || ""),
            method: String(opts.method || "GET"),
            headers: opts.headers || {},
            data: opts.data != null ? String(opts.data) : null,
            timeout: typeof opts.timeout === "number" ? opts.timeout : 0
        }).then(
            function (response) {
                const enriched = Object.assign({ readyState: 4 }, response || {});
                if (typeof opts.onload === "function") {
                    opts.onload(enriched);
                }
                if (typeof opts.onloadend === "function") {
                    opts.onloadend(enriched);
                }
            },
            function (err) {
                const errObj = { error: String((err && err.message) || err) };
                if (typeof opts.onerror === "function") {
                    opts.onerror(errObj);
                }
                if (typeof opts.onloadend === "function") {
                    opts.onloadend(errObj);
                }
            }
        );
        return { abort: function () {} };
    };

    window.GM = {
        info: gmInfo,
        getValue: window.GM_getValue,
        setValue: window.GM_setValue,
        deleteValue: window.GM_deleteValue,
        listValues: window.GM_listValues,
        getResourceText: window.GM_getResourceText,
        getResourceUrl: window.GM_getResourceURL,
        openInTab: window.GM_openInTab,
        setClipboard: window.GM_setClipboard,
        addStyle: window.GM_addStyle,
        registerMenuCommand: window.GM_registerMenuCommand,
        xmlHttpRequest: window.GM_xmlhttpRequest
    };
})();
