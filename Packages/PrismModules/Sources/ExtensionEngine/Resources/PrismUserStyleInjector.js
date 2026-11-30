(function () {
    "use strict";
    if (window.__prismInjectUserStyle) {
        return;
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
            const target = document.head || document.documentElement;
            if (target) {
                target.appendChild(styleEl);
            }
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
