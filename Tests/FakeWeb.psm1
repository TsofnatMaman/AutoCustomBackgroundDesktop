# Answers the requests of install.ps1 to GitHub from memory.

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;

public class FakeWeb : IWebRequestCreate {
    public static readonly Dictionary<string, byte[]> Files = new Dictionary<string, byte[]>();
    public WebRequest Create(Uri uri) { return new FakeWebRequest(uri); }
}
public class FakeWebRequest : WebRequest {
    readonly Uri uri;
    public FakeWebRequest(Uri uri) { this.uri = uri; }
    public string UserAgent { get; set; }
    public override int Timeout { get; set; }
    public override WebResponse GetResponse() {
        if (string.IsNullOrEmpty(UserAgent)) throw new WebException("403: no user agent");
        byte[] bytes;
        if (!FakeWeb.Files.TryGetValue(uri.AbsoluteUri, out bytes)) throw new WebException("404: " + uri);
        return new FakeWebResponse(bytes);
    }
}
public class FakeWebResponse : WebResponse {
    readonly byte[] bytes;
    public FakeWebResponse(byte[] bytes) { this.bytes = bytes; }
    public override Stream GetResponseStream() { return new MemoryStream(bytes); }
    public override void Close() { }
}
'@
foreach ($site in 'https://api.github.com/', 'https://raw.githubusercontent.com/') {
    [Net.WebRequest]::RegisterPrefix($site, [FakeWeb]::new()) | Out-Null
}

function Set-WebFile([hashtable]$Files) {
    # The files that the web has now: bytes or text, by address.
    [FakeWeb]::Files.Clear()
    foreach ($url in $Files.Keys) {
        [FakeWeb]::Files[$url] = if ($Files[$url] -is [byte[]]) { $Files[$url] } else { [Text.Encoding]::UTF8.GetBytes($Files[$url]) }
    }
}

Export-ModuleMember -Function Set-WebFile
