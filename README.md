# Local Cost Guide

A self-updating cost-of-living guide, starting with the Phoenix metro. It builds city pages, city-vs-city comparisons, grocery stores by price range with weekly-ad links, gas, pharmacies, mechanics with "See what locals say" links, Phoenix crime by ZIP code and local money news. It installs on Android and iPhone as a progressive web app.

## How it works

| Step | File | What it does |
|---|---|---|
| 1 | `scripts/fetch-data.ps1` | Downloads free public data into `data/*.json` |
| 2 | `scripts/build-site.ps1` | Turns the data into static HTML pages in `site/` |
| 3 | `.github/workflows/refresh.yml` | Runs steps 1 and 2 daily on GitHub and publishes for free |

Everything runs in PowerShell (built into Windows; GitHub runs it too).

## Run it on your PC

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\fetch-data.ps1
powershell -ExecutionPolicy Bypass -File .\scripts\build-site.ps1
```

Then open `site/index.html`, or serve the `site` folder to test the app install.

## Change things

- **Cities:** `config/cities.json`
- **Store chains, price tiers and weekly-ad links:** `config/chains.json`
- **Site name, ways-to-save tips and the coming-soon list:** `config/site.json` (set `baseUrl` once you have a web address, to get a sitemap for Google)

## Data sources

Zillow Research (home values, rents), City of Phoenix Open Data (crime), OpenStreetMap (businesses), Google News RSS (headlines and links only). Reviews are never copied; the app links out to them.
