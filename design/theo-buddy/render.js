const { chromium } = require('playwright');
(async () => {
  const [,, input, output, w, h] = process.argv;
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: +w, height: +h }, deviceScaleFactor: 1 });
  await page.goto('file://' + input);
  await page.screenshot({ path: output, omitBackground: true });
  await browser.close();
})();
