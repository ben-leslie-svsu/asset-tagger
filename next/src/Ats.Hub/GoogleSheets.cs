using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using System.Text.RegularExpressions;
using Ats.Core;

namespace Ats.Hub;

/// <summary>Google Sheets, with the permission kept on this computer. What goes in is encrypted before it gets here.</summary>
sealed partial class GoogleSheets(SheetKeys keys, GoogleSignIn google) : ISheets
{
    static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(60) };
    string _token = "", _for = ""; DateTimeOffset _until;

    [GeneratedRegex(@"/spreadsheets/(?:u/\d+/)?d/([A-Za-z0-9_-]{20,})")] private static partial Regex Link();
    [GeneratedRegex(@"^[A-Za-z0-9_-]{20,}$")] private static partial Regex Bare();

    /// <summary>From the link in the browser's address bar, or the ID itself.</summary>
    public static string IdFrom(string text) => Link().Match(text.Trim()) is { Success: true } m ? m.Groups[1].Value : Bare().IsMatch(text.Trim()) ? text.Trim()
        : throw new RefusedException("That is not the link of a Google Sheet. Open the Sheet, and copy the address from the browser.");

    // ------------------------------------------------------------ what the sync needs

    public async Task<List<string>> Tabs(string sheet) => [.. (await Call(HttpMethod.Get, $"{sheet}?fields=sheets.properties.title")).GetProperty("sheets").EnumerateArray().Select(s => s.GetProperty("properties").GetProperty("title").GetString()!)];

    public async Task AddTabs(string sheet, IReadOnlyList<string> names) =>
        await Call(HttpMethod.Post, $"{sheet}:batchUpdate", new { requests = names.Select(n => new { addSheet = new { properties = new { title = n } } }) });

    public async Task<List<(string A, string B)>> Read(string sheet, string tab, long from)
    {
        try
        {
            var r = await Call(HttpMethod.Get, $"{sheet}/values/{Uri.EscapeDataString($"'{tab}'!A{from}:B")}?majorDimension=ROWS");
            return !r.TryGetProperty("values", out var v) ? [] : [.. v.EnumerateArray().Select(row => (Cell(row, 0), Cell(row, 1)))];
        }
        catch (PastTheEndException) { return []; }
        static string Cell(JsonElement row, int i) => row.GetArrayLength() > i ? row[i].ToString() : "";
    }

    public async Task Append(string sheet, string tab, IReadOnlyList<(string A, string B)> rows) =>
        await Call(HttpMethod.Post, $"{sheet}/values/{Uri.EscapeDataString($"'{tab}'!A:B")}:append?valueInputOption=RAW&insertDataOption=INSERT_ROWS", new { majorDimension = "ROWS", values = rows.Select(r => new[] { r.A, r.B }) });

    // ------------------------------------------------------------ what the old station's Sheet needs (OldStationSender)

    /// <summary>Cells as text, row by row. A tab that isn't there, or a range past its end, gives nothing.</summary>
    public async Task<List<List<string>>> Cells(string sheet, string tab, string cells)
    {
        try
        {
            var r = await Call(HttpMethod.Get, $"{sheet}/values/{Uri.EscapeDataString($"'{tab}'!{cells}")}?majorDimension=ROWS");
            return !r.TryGetProperty("values", out var v) ? [] : [.. v.EnumerateArray().Select(row => row.EnumerateArray().Select(c => c.ToString()).ToList())];
        }
        catch (PastTheEndException) { return []; }
    }

    /// <summary>Rows of three cells (Key, Station, Data), added after the last.</summary>
    public async Task AppendRows(string sheet, string tab, IReadOnlyList<string[]> rows) =>
        await Call(HttpMethod.Post, $"{sheet}/values/{Uri.EscapeDataString($"'{tab}'!A:C")}:append?valueInputOption=RAW&insertDataOption=INSERT_ROWS", new { majorDimension = "ROWS", values = rows });

    // ------------------------------------------------------------ talking to Google

    /// <summary>The tab doesn't go that far.</summary>
    sealed class PastTheEndException : Exception;

    async Task<JsonElement> Call(HttpMethod method, string path, object? body = null)
    {
        for (var again = false; ; again = true)
        {
            var token = await Token();
            using var q = new HttpRequestMessage(method, $"{google.Origin("https://sheets.googleapis.com")}/v4/spreadsheets/{path}");
            q.Headers.Authorization = new("Bearer", token);
            if (body != null) q.Content = JsonContent.Create(body);
            var (code, json) = await Send(q);
            if (code == HttpStatusCode.OK) return json;
            if (code == HttpStatusCode.Unauthorized && !again) { _token = ""; continue; }
            var said = Said(json);
            throw (int)code switch
            {
                400 when said.Contains("exceeds grid limits", StringComparison.OrdinalIgnoreCase) => new PastTheEndException(),
                401 => new SheetException("Google doesn't accept the permission this computer has any more. Allow Google Sheets again in Settings."),
                403 when said.Contains("has not been used", StringComparison.OrdinalIgnoreCase) || said.Contains("disabled", StringComparison.OrdinalIgnoreCase) => new SheetException("The Google Sheets API is not turned on in the Cloud project that ATS uses. Turn it on there, and try again in a few minutes."),
                403 when !said.Contains("quota", StringComparison.OrdinalIgnoreCase) => new SheetException($"{keys.Account} may not change that Sheet. In Google Sheets, share it with that account as an editor."),
                404 => new SheetException($"There is no Sheet at that link, or {keys.Account} can't see it."),
                403 or 429 or >= 500 => new SheetException("Google is busy. ATS tries again by itself.", true),
                _ => new SheetException($"Google didn't accept that: {(said == "" ? $"error {(int)code}" : said)}"),
            };
        }
    }

    /// <summary>Good for an hour each. Asked for with the permission.</summary>
    async Task<string> Token()
    {
        var permission = keys.Permission;
        if (permission == "") throw new SheetException("Google Sheets is not allowed on this computer yet.");
        if (_token != "" && _for == permission && _until > DateTimeOffset.UtcNow) return _token;
        var c = google.Read();
        using var q = new HttpRequestMessage(HttpMethod.Post, c.TokenUri) { Content = new FormUrlEncodedContent(new Dictionary<string, string> { ["client_id"] = c.Id, ["client_secret"] = c.Secret, ["refresh_token"] = permission, ["grant_type"] = "refresh_token" }) };
        var (code, json) = await Send(q);
        if (code != HttpStatusCode.OK)
            throw (int)code is 429 or >= 500 ? new SheetException("Google is busy. ATS tries again by itself.", true) : new SheetException("Google doesn't accept the permission this computer has any more. Allow Google Sheets again in Settings.");
        (_token, _for, _until) = (json.GetProperty("access_token").GetString()!, permission, DateTimeOffset.UtcNow.AddSeconds((json.TryGetProperty("expires_in", out var s) ? s.GetInt32() : 3600) - 120));
        return _token;
    }

    static async Task<(HttpStatusCode, JsonElement)> Send(HttpRequestMessage q)
    {
        q.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        try
        {
            using var r = await Http.SendAsync(q); var text = await r.Content.ReadAsStringAsync();
            // A filter's or a hotel's page instead of Google's answer is as good as no internet.
            try { using var doc = JsonDocument.Parse(text == "" ? "{}" : text); return (r.StatusCode, doc.RootElement.Clone()); }
            catch (JsonException) { throw new SheetException("Something other than Google answered. Check the internet connection.", true); }
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or IOException) { throw new SheetException("Google can't be reached.", true); }
    }

    static string Said(JsonElement json) => json.ValueKind == JsonValueKind.Object && json.TryGetProperty("error", out var e) && e.ValueKind == JsonValueKind.Object && e.TryGetProperty("message", out var m) ? m.GetString() ?? "" : "";
}
