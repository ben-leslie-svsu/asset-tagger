using System.Globalization;
using Ats.Data;

namespace Ats.Core;

/// <summary>One device Google is to be told about, as ATS has it now.</summary>
public sealed record GoogleAsk(long Id, int Asks, long DeviceId, string Serial, string Asset, string Type, string Kind, string User, int Tries, string TriedAt);

/// <summary>A line of the record of what was sent to Google, or would have been.</summary>
public sealed record GoogleSent(long Id, string AskedAt, string Asset, string Serial, string State, string Kind, string Plan, string Note, int Tries);

/// <summary>
/// What a hand-out or check-in tells Google, as the current ATS does (21-Workspace.ps1, Get-GoogleSyncRows): a hand-out
/// sets the asset ID and the user (the student ID, nothing else); a check-in clears the user and fills in an asset ID
/// Google doesn't have. Only what differs is sent.
/// </summary>
public static class GooglePlan
{
    public sealed record Field(string Name, string Was, string Now);

    public static List<Field> For(string kind, string asset, string user, string googleAsset, string googleUser)
    {
        var list = new List<Field>();
        if (kind == "HandOut")
        {
            if (asset != "" && googleAsset.Trim() != asset) list.Add(new("annotatedAssetId", googleAsset, asset));
            if (user != "" && googleUser.Trim() != user) list.Add(new("annotatedUser", googleUser, user));
        }
        else
        {
            if (asset != "" && googleAsset.Trim() == "") list.Add(new("annotatedAssetId", googleAsset, asset));
            if (googleUser.Trim() != "") list.Add(new("annotatedUser", googleUser, ""));
        }
        return list;
    }

    public static string Text(IEnumerable<Field> plan) => string.Join('\n', plan.Select(f => $"{f.Name}: {Shown(f.Was)} to {Shown(f.Now)}"));
    static string Shown(string v) => v == "" ? "(none)" : v;

    /// <summary>Google keeps Chromebooks only: an iPad or Mac is Jamf's, a Windows PC neither.</summary>
    public static bool Keeps(string type) => type.Contains("chromebook", StringComparison.OrdinalIgnoreCase);
}

public sealed partial class Station
{
    /// <summary>The devices waiting for Google, oldest first; one tried lately waits its turn.</summary>
    public List<GoogleAsk> GoogleWaiting(TimeSpan retryAfter, int max = 20)
    {
        var before = Now.Add(-retryAfter).UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);
        var list = new List<GoogleAsk>();
        foreach (var r in _cn.Rows("SELECT id, device_id, tries, COALESCE(tried_at, ''), asks FROM google_send WHERE state = 'waiting' AND (tried_at IS NULL OR tried_at < ?1) ORDER BY id LIMIT ?2", before, max))
        {
            Device d;
            try { d = GetDevice(long.Parse(r[1], CultureInfo.InvariantCulture)); }
            catch (RefusedException) { GoogleGone(long.Parse(r[0], CultureInfo.InvariantCulture)); continue; }
            // A loaner's user isn't set (the current ATS gives loaners none): it is told as checked in.
            var user = d.Holder is { Loan: false } h ? h.PersonKey : "";
            list.Add(new(long.Parse(r[0], CultureInfo.InvariantCulture), int.Parse(r[4], CultureInfo.InvariantCulture), d.Id, d.Serial, d.Asset, d.Type, user == "" ? "CheckIn" : "HandOut", user, int.Parse(r[2], CultureInfo.InvariantCulture), r[3]));
        }
        return list;
    }

    /// <summary>Settled: sent, matched already, locked (would have been sent) or skipped. Not if it changed again meanwhile: then it is looked at again.</summary>
    public void GoogleDone(GoogleAsk a, string state, string plan, string note) =>
        _cn.Run("UPDATE google_send SET state = ?3, kind = ?4, plan = ?5, note = ?6, tries = tries + 1, tried_at = ?7 WHERE id = ?1 AND asks = ?2 AND state = 'waiting'", a.Id, a.Asks, state, a.Kind, plan, note, GoogleStamp());

    /// <summary>Not settled: tried again later.</summary>
    public void GoogleRetry(GoogleAsk a, string note) =>
        _cn.Run("UPDATE google_send SET kind = ?3, note = ?4, tries = tries + 1, tried_at = ?5 WHERE id = ?1 AND asks = ?2 AND state = 'waiting'", a.Id, a.Asks, a.Kind, note, GoogleStamp());

    void GoogleGone(long id) => _cn.Run("UPDATE google_send SET state = 'skipped', note = 'The device isn''t in the records any more.', tried_at = ?2 WHERE id = ?1", id, GoogleStamp());

    public List<GoogleSent> GoogleSends(int max = 200) => [.. _cn.Rows(
        "SELECT g.id, g.asked_at, COALESCE(t.asset_id, ''), d.serial, g.state, g.kind, g.plan, g.note, g.tries FROM google_send g JOIN device d ON d.id = g.device_id " +
        "LEFT JOIN tag t ON t.device_id = d.id AND t.ended_at IS NULL ORDER BY g.id DESC LIMIT ?1", max)
        .Select(r => new GoogleSent(long.Parse(r[0], CultureInfo.InvariantCulture), r[1], r[2], r[3], r[4], r[5], r[6], r[7], int.Parse(r[8], CultureInfo.InvariantCulture)))];

    string GoogleStamp() => Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);
}
