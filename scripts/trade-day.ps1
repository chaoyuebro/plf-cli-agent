# Trade-day key for skill-side catalog caches.
#
# One trading day starts at 21:00 Beijing time (the night session that belongs
# to the NEXT calendar day) and runs through 15:00 the following afternoon.
# Weekend dates roll forward to Monday, so Fri 21:00 - Sun 24:00 share a single
# key and one catalog fetch covers the whole weekend.
#
# Public holidays are not modelled: on a holiday the key changes and the cache
# simply refreshes once more. A redundant fetch is harmless; a stale catalog is
# not, so the rule always errs towards refreshing.

function Get-PlfTradeDayKey {
    param([datetime]$Now = [datetime]::Now)
    $day = $Now.Date
    if ($Now.Hour -ge 21) { $day = $day.AddDays(1) }
    while ($day.DayOfWeek -eq [DayOfWeek]::Saturday -or
        $day.DayOfWeek -eq [DayOfWeek]::Sunday) {
        $day = $day.AddDays(1)
    }
    return $day.ToString('yyyyMMdd')
}
