(function () {
    "use strict";
    if (window.__prismWebExtBridgeLoaded) {
        return;
    }
    window.__prismWebExtBridgeLoaded = true;

    const extId = String(window.__PRISM_EXTENSION_ID__ || "");
    const runtimeListeners = new Set();
    const storageListeners = new Set();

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

    function withCallback(promise, callback) {
        if (typeof callback === "function") {
            promise.then(
                function (result) {
                    callback(result);
                },
                function () {
                    callback(undefined);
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
                    invokeNative("storage.set", { area: area, items: items || {} }),
                    callback
                );
            },
            remove: function (keys, callback) {
                const list = typeof keys === "string" ? [keys] : Array.isArray(keys) ? keys : [];
                return withCallback(
                    invokeNative("storage.remove", { area: area, keys: list }),
                    callback
                );
            },
            clear: function (callback) {
                return withCallback(
                    invokeNative("storage.clear", { area: area }),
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
            getURL: function (path) {
                const clean = String(path || "").replace(/^\/+/, "");
                return "prism-ext://" + extId + "/" + clean;
            },
            getManifest: function () {
                return {};
            },
            getPlatformInfo: function (callback) {
                return withCallback(invokeNative("runtime.getPlatformInfo", {}), callback);
            },
            sendMessage: function (message, optionsOrCallback, maybeCallback) {
                const callback = typeof optionsOrCallback === "function" ? optionsOrCallback : maybeCallback;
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
            sendMessage: function (tabId, message, callback) {
                return withCallback(
                    invokeNative("tabs.sendMessage", { tabId: tabId, message: message }),
                    callback
                );
            }
        },
        scripting: {
            executeScript: function (injection, callback) {
                const target = (injection && injection.target) || {};
                const code = typeof injection.func === "function"
                    ? "(" + injection.func.toString() + ")()"
                    : String(injection.code || "");
                return withCallback(
                    invokeNative("scripting.executeScript", { tabId: target.tabId, code: code }),
                    callback
                );
            },
            insertCSS: function (injection, callback) {
                const target = (injection && injection.target) || {};
                return withCallback(
                    invokeNative("scripting.insertCSS", { tabId: target.tabId, css: String(injection.css || "") }),
                    callback
                );
            },
            removeCSS: function (injection, callback) {
                const target = (injection && injection.target) || {};
                return withCallback(
                    invokeNative("scripting.removeCSS", { tabId: target.tabId, css: String(injection.css || "") }),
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
        let responseValue;
        runtimeListeners.forEach(function (fn) {
            try {
                const res = fn(message, { id: extId }, function (reply) {
                    responseValue = reply;
                });
                if (res !== undefined && res !== true) {
                    responseValue = res;
                }
            } catch (_) {}
        });
        return responseValue;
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
    window.GM_addStyle = function (css) {
        const style = document.createElement("style");
        style.textContent = String(css || "");
        (document.head || document.documentElement).appendChild(style);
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
                if (typeof opts.onload === "function") {
                    opts.onload(response);
                }
            },
            function (err) {
                if (typeof opts.onerror === "function") {
                    opts.onerror({ error: String(err && err.message || err) });
                }
            }
        );
        return { abort: function () {} };
    };

    window.GM = {
        getValue: window.GM_getValue,
        setValue: window.GM_setValue,
        deleteValue: window.GM_deleteValue,
        listValues: window.GM_listValues,
        getResourceText: window.GM_getResourceText,
        getResourceUrl: window.GM_getResourceURL,
        openInTab: window.GM_openInTab,
        setClipboard: window.GM_setClipboard,
        xmlHttpRequest: window.GM_xmlhttpRequest
    };
})();
