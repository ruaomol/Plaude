// Read-only fixture interactions for the production WKWebView snapshot harness.
(() => {
  for (const group of document.querySelectorAll('.activity-group')) group.querySelector('button')?.click();
  let attempts = 0;
  const expand = () => {
    const buttons = [...document.querySelectorAll('.activity-group button')].filter(button => /^(Bash|已编辑文件|Future plugin tool)/.test(button.textContent.trim()));
    if (buttons.length < 4 && ++attempts < 30) { setTimeout(expand, 50); return; }
    buttons.forEach(button => button.click());
    setTimeout(() => {
      document.querySelector('.transcript-scroll').scrollTop = 0;
      window.__out = JSON.stringify({
        errors: window.__errs,
        sections: [...document.querySelectorAll('.tool-code-section')].map(section => {
          const code = section.querySelector('code');
          return {title: section.querySelector('p')?.textContent, text: code?.textContent,
            font: code && getComputedStyle(code).fontFamily,
            size: code && getComputedStyle(code).fontSize,
            colors: [...section.querySelectorAll('span[style]')].map(span => ({text: span.textContent, color: getComputedStyle(span).color}))};
        }),
        scriptNodesInTools: document.querySelectorAll('.tool-code-section script').length,
        pageOverflow: document.documentElement.scrollWidth > innerWidth
      });
    }, 600);
  };
  expand();
  return 'Expanding fixture tool disclosures';
})();
