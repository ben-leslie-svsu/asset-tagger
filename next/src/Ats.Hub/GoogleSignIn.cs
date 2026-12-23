using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Ats.Core;

namespace Ats.Hub;

/// <summary>
/// Google says who is at the screen, the way desktop apps ask (17-Google.ps1): Google's own page opens in the browser,
/// and sends back a code that only this program can use, once. ATS never sees the password. Signing in asks for nothing
/// but the address, and keeps nothing that would open the account. Sharing with a front office asks for Google Sheets
/// too, once for each computer, and keeps that permission (SheetKeys).
/// </summary>
sealed class GoogleSignIn(string folder)
{
    internal sealed record Client(string Id, string Secret, string AuthUri, string TokenUri);
    sealed record Waiting(string State, string Verifier, string Redirect, Client Client, bool Sheets, DateTimeOffset At, bool Admin = false);
    /// <summary>Who it is, and with Google Sheets (or Connections' admin sign-in), the permission to keep.</summary>
    public sealed record Answer(string Email, bool Sheets, string Permission, bool Admin = false, bool Drive = false);

    public const string Path = "/signed-in";
    const string SheetsScope = "https://www.googleapis.com/auth/spreadsheets";
    /// <summary>Connections: Chrome devices (read; changed only once sending is unlocked), and Drive for Add a school's folder and Sheet.</summary>
    internal const string DevicesScope = "https://www.googleapis.com/auth/admin.directory.device.chromeos", DriveScope = "https://www.googleapis.com/auth/drive";
    static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(20) };
    Waiting? _waiting;

    /// <summary>The Cloud project's client file, beside the database: client_secret*.json.</summary>
    string? File => Directory.Exists(folder) ? Directory.GetFiles(folder, "client_secret*.json").Order(StringComparer.Ordinal).FirstOrDefault() : null;
    public bool Ready => File != null;

    /// <summary>Google's own address, or in a test build with the tests' client file, the stand-in on this computer.</summary>
    public string Origin(string real) => StandIn && new Uri(Read().TokenUri) is { IsLoopback: true } u ? u.GetLeftPart(UriPartial.Authority) : real;

    internal Client Read()
    {
        var file = File ?? throw new RefusedException("There is no Google client file. Put the client_secret...json that ATS uses beside the database.");
        try
        {
            using var doc = JsonDocument.Parse(System.IO.File.ReadAllText(file));
            if (!doc.RootElement.TryGetProperty("installed", out var c))
                throw new RefusedException(doc.RootElement.TryGetProperty("web", out _) ? "The Google client file is for a web application. In the Cloud project, make an OAuth client of type Desktop app and use its file." : "The Google client file has no Desktop app client in it.");
            string Get(string name, string fallback) => c.TryGetProperty(name, out var v) && v.GetString() is { Length: > 0 } s ? s : fallback;
            var it = new Client(Get("client_id", ""), Get("client_secret", ""), Get("auth_uri", "https://accounts.google.com/o/oauth2/auth"), Get("token_uri", "https://oauth2.googleapis.com/token"));
            if (it.Id == "") throw new RefusedException("The Google client file has no Desktop app client in it.");
            if (!Safe(it.AuthUri) || !Safe(it.TokenUri)) throw new RefusedException("The Google client file has an address in it that isn't https.");
            // The id_token's signature isn't checked (it comes straight from the token address), so only Google's own will do (the stand-in only in a test build).
            if (!StandIn && !(Uri.TryCreate(it.TokenUri, UriKind.Absolute, out var t) && t.Host.Equals("oauth2.googleapis.com", StringComparison.OrdinalIgnoreCase))) throw new RefusedException("The Google client file names a token address that isn't Google's.");
            return it;
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or IOException or UnauthorizedAccessException) { throw new RefusedException($"The Google client file can't be read: {System.IO.Path.GetFileName(file)}."); }
    }

    /// <summary>
    /// https only. The tests' stand-in for Google, on this computer, is allowed only in a test (Debug) build: in the
    /// program itself, a client file that points there can't be used to sign in as anybody.
    /// </summary>
    static bool Safe(string uri) => Uri.TryCreate(uri, UriKind.Absolute, out var u) && (u.Scheme == Uri.UriSchemeHttps || (StandIn && u.Scheme == Uri.UriSchemeHttp && u.IsLoopback));
#if DEBUG
    internal const bool StandIn = true;
#else
    internal const bool StandIn = false;
#endif
    static string Random(int bytes) => Base64Url(RandomNumberGenerator.GetBytes(bytes));
    static string Base64Url(byte[] b) => Convert.ToBase64String(b).TrimEnd('=').Replace('+', '-').Replace('/', '_');

    /// <summary>Where to send the browser. The answer comes back to this program's own address.</summary>
    public string Start(int port, bool sheets = false, bool admin = false)
    {
        var c = Read();
        var w = _waiting = new(Random(24), Random(48), $"http://127.0.0.1:{port}{Path}", c, sheets, DateTimeOffset.UtcNow, admin);
        var keep = sheets || admin;
        var ask = new (string, string)[]
        {
            ("client_id", c.Id), ("redirect_uri", w.Redirect), ("response_type", "code"), ("scope", admin ? $"openid email {DevicesScope} {DriveScope}" : sheets ? $"openid email {SheetsScope}" : "openid email"), ("code_challenge", Base64Url(SHA256.HashData(Encoding.ASCII.GetBytes(w.Verifier)))),
            ("code_challenge_method", "S256"), ("state", w.State), ("prompt", keep ? "consent select_account" : "select_account"), ("access_type", keep ? "offline" : "online"),
        };
        return $"{c.AuthUri}?{string.Join('&', ask.Select(a => $"{a.Item1}={Uri.EscapeDataString(a.Item2)}"))}";
    }

    /// <summary>The browser is back. Returns who Google says it is, or refuses.</summary>
    public async Task<Answer> Finish(string? state, string? code, string? error)
    {
        // Each one is good for one answer, for ten minutes. Anything else wasn't asked for.
        var w = _waiting;
        if (w == null || state == null || !CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(state), Encoding.UTF8.GetBytes(w.State))) throw new RefusedException("That sign-in wasn't started here, so it was ignored. Try again.");
        if (Interlocked.CompareExchange(ref _waiting, null, w) != w) throw new RefusedException("That sign-in has been used already. Try again.");
        if (DateTimeOffset.UtcNow - w.At > TimeSpan.FromMinutes(10)) throw new RefusedException("That took too long. Try again.");
        if (error == "access_denied") throw new RefusedException("Sign-in was cancelled.");
        if (error != null || string.IsNullOrEmpty(code)) throw new RefusedException($"Google didn't sign you in{(error == null ? "" : $" ({error})")}.");
        try
        {
            using var q = new HttpRequestMessage(HttpMethod.Post, w.Client.TokenUri)
            {
                Content = new FormUrlEncodedContent(new Dictionary<string, string> { ["code"] = code, ["client_id"] = w.Client.Id, ["client_secret"] = w.Client.Secret, ["redirect_uri"] = w.Redirect, ["grant_type"] = "authorization_code", ["code_verifier"] = w.Verifier }),
            };
            q.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
            using var r = await Http.SendAsync(q);
            using var doc = JsonDocument.Parse(await r.Content.ReadAsStringAsync());
            if (r.StatusCode != HttpStatusCode.OK) throw new RefusedException($"Google didn't sign you in: {(doc.RootElement.TryGetProperty("error_description", out var d) ? d.GetString() : $"error {(int)r.StatusCode}")}.");
            var email = Email(doc.RootElement.GetProperty("id_token").GetString()!, w.Client.Id);
            var granted = doc.RootElement.TryGetProperty("scope", out var sc) ? sc.GetString()!.Split(' ') : [];
            string Kept() => doc.RootElement.TryGetProperty("refresh_token", out var keep) && keep.GetString() is { Length: > 0 } p ? p : throw new RefusedException("Google didn't give a permission to keep. Try again.");
            if (w.Admin)
            {
                if (!granted.Contains(DevicesScope)) throw new RefusedException("Chrome devices was not allowed. Sign in again as the Workspace admin account, and tick the boxes on Google's page.");
                return new(email, false, Kept(), true, granted.Contains(DriveScope));
            }
            if (!w.Sheets) return new(email, false, "");
            // Google's page has a box for each thing that is asked, and it can be left empty.
            if (!doc.RootElement.TryGetProperty("scope", out var scope) || !scope.GetString()!.Split(' ').Contains(SheetsScope)) throw new RefusedException("Google Sheets was not allowed. Try again, and tick the box for Google Sheets on Google's page.");
            return new(email, true, doc.RootElement.TryGetProperty("refresh_token", out var keep) && keep.GetString() is { Length: > 0 } p ? p : throw new RefusedException("Google didn't give a permission to keep. Try again."));
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { throw new RefusedException("Google can't be reached. Check the internet connection, then try again."); }
        catch (Exception e) when (e is JsonException or KeyNotFoundException or InvalidOperationException or FormatException or IndexOutOfRangeException) { throw new RefusedException("Google's answer couldn't be read. Try again."); }
    }

    /// <summary>It came straight from Google over https, so its signature isn't checked again (OpenID Connect, 3.1.3.7).</summary>
    static string Email(string token, string client)
    {
        var part = token.Split('.')[1].Replace('-', '+').Replace('_', '/');
        using var doc = JsonDocument.Parse(Convert.FromBase64String(part.PadRight(part.Length + (4 - part.Length % 4) % 4, '=')));
        var o = doc.RootElement;
        if (o.GetProperty("aud").GetString() != client || DateTimeOffset.FromUnixTimeSeconds(o.GetProperty("exp").GetInt64()) < DateTimeOffset.UtcNow.AddMinutes(-5)) throw new RefusedException("Google's answer was for something else. Try again.");
        if (!o.TryGetProperty("email", out var e) || e.GetString() is not { Length: > 0 } email || (o.TryGetProperty("email_verified", out var v) && v.ToString().Equals("false", StringComparison.OrdinalIgnoreCase))) throw new RefusedException("Google didn't say which account that is.");
        return email;
    }
}
