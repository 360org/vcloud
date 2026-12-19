const path = require('path');
const fs = require('fs');
const { execSync } = require('child_process');
const { pathToFileURL } = require('url');

function loadPuppeteer() {
  try {
    return require('puppeteer');
  } catch (_) {
    try {
      const globalRoot = execSync('npm root -g', { encoding: 'utf8' }).trim();
      return require(path.join(globalRoot, 'puppeteer'));
    } catch (err) {
      throw new Error(
        'Cannot find puppeteer (local or global). Install with: npm install -g puppeteer'
      );
    }
  }
}

function findSystemBrowser() {
  const candidates = [
    process.env.CHROME_PATH,
    'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
    'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe',
    'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
    'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe',
    '/usr/bin/google-chrome',
    '/usr/bin/chromium',
    '/usr/bin/chromium-browser',
  ].filter(Boolean);
  return candidates.find((p) => fs.existsSync(p));
}

const inputArg = process.argv[2];
const outputArg = process.argv[3];

if (!inputArg) {
  console.error('Usage: node render.js <input.html> [output.png]');
  process.exit(1);
}

const inputPath = path.resolve(inputArg);
if (!fs.existsSync(inputPath)) {
  console.error(`Input file not found: ${inputPath}`);
  process.exit(1);
}

const outputPath = outputArg
  ? path.resolve(outputArg)
  : inputPath.replace(/\.html?$/i, '.png');

const puppeteer = loadPuppeteer();

(async () => {
  const executablePath = findSystemBrowser();
  const launchOpts = { headless: true };
  if (executablePath) {
    launchOpts.executablePath = executablePath;
  }

  const browser = await puppeteer.launch(launchOpts);
  try {
    const page = await browser.newPage();
    await page.setViewport({ width: 1600, height: 1200, deviceScaleFactor: 2 });
    await page.goto(pathToFileURL(inputPath).href, { waitUntil: 'networkidle0', timeout: 30000 });
    await page.waitForSelector('#container svg', { timeout: 15000 });
    const element = await page.$('#container');
    if (!element) {
      throw new Error('Element #container not found in input HTML.');
    }
    fs.mkdirSync(path.dirname(outputPath), { recursive: true });
    await element.screenshot({ path: outputPath });
    console.log(`Rendered: ${outputPath}`);
  } finally {
    await browser.close();
  }
})().catch((err) => {
  console.error(err.message || err);
  process.exit(1);
});
