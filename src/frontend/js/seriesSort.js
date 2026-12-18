/* digib00age — how a series page's "Newest" sort reads its issues' dates (v2.14 follow-up, 2026-12-18).

   An issue's cover date is its year and month. Many have no month (2,484 of 2000 AD's 2,500 have none), and a
   missing month used to count as month 0, which put an undated #2500 below an older issue that had one. Issue
   numbers rise with dates, so an issue with no month takes the month of the nearest lower-numbered issue of the
   same year that has one. The Desktop Reader's organise.ts does the same (inferMonths); keep them in step. */

// The numeric value of an issue number; odd ones ("Annual") and none at all have no place in the order.
function seriesIssueNumber(issue) {
  const n = parseFloat(issue.number);
  return Number.isNaN(n) ? null : n;
}

// Map of issue id -> month (0 when no month can be told) for the issues of one series.
function inferSeriesMonths(issues) {
  const months = new Map();
  const byYear = new Map();
  for (const issue of issues) {
    months.set(issue.id, issue.month || 0);
    if (!issue.year || seriesIssueNumber(issue) === null) continue;
    if (!byYear.has(issue.year)) byYear.set(issue.year, []);
    byYear.get(issue.year).push(issue);
  }
  for (const list of byYear.values()) {
    list.sort((a, b) => seriesIssueNumber(a) - seriesIssueNumber(b));
    let carried = 0;
    for (const issue of list) {
      if (issue.month) carried = issue.month;
      else months.set(issue.id, carried);
    }
  }
  return months;
}

// Order by issue number; ones with no number follow the numbered.
function compareSeriesIssueNumbers(a, b) {
  const na = seriesIssueNumber(a);
  const nb = seriesIssueNumber(b);
  if (na === null || nb === null) return (na === null) - (nb === null);
  return na - nb;
}

// For the Node tests; a browser has no `module`.
if (typeof module !== 'undefined') {
  module.exports = { inferSeriesMonths, compareSeriesIssueNumbers };
}
