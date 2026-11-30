(function () {
    "use strict";
    if (window.__prismInjectUserStyle) {
        return;
    }

    function appendStyleSafely(styleEl) {
        const target = document.head || document.documentElement;
        if (target) {
            target.appendChild(styleEl);
            return;
        }
        const attachNow = function () {
            const root = document.head || document.documentElement;
            if (root && !styleEl.parentNode) {
                root.appendChild(styleEl);
                return true;
            }
            return false;
        };
        if (typeof MutationObserver === "function") {
            const observer = new MutationObserver(function () {
                if (attachNow()) {
                    observer.disconnect();
                }
            });
            observer.observe(document, { childList: true, subtree: true });
        }
        document.addEventListener("DOMContentLoaded", attachNow, { once: true });
    }

    window.__prismInjectUserStyle = function (styleId, cssText) {
        const id = String(styleId || "");
        const css = String(cssText || "");
        if (!id || !css) {
            return null;
        }
        const selector = 'style[data-prism-userstyle="' + id.replace(/"/g, '\\"') + '"]';
        let styleEl = document.querySelector(selector);
        if (!styleEl) {
            styleEl = document.createElement("style");
            styleEl.setAttribute("data-prism-userstyle", id);
            appendStyleSafely(styleEl);
        }
        styleEl.textContent = css;
        return styleEl;
    };

    window.__prismRemoveUserStyle = function (styleId) {
        const id = String(styleId || "");
        if (!id) return;
        const selector = 'style[data-prism-userstyle="' + id.replace(/"/g, '\\"') + '"]';
        const el = document.querySelector(selector);
        if (el && el.parentNode) {
            el.parentNode.removeChild(el);
        }
    };
})();
