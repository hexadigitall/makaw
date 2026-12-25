using System.Text.Json;
using Makaw.Desktop.Domain;

var cases = new (string Input, AddressError Result, string? Destination)[]
{
    ("   ", AddressError.Empty, null),
    (" makaw.test/docs?q=pdf ", AddressError.None, "https://makaw.test/docs?q=pdf"),
    ("makaw.test:444/docs", AddressError.None, "https://makaw.test:444/docs"),
    ("https://makaw.test/", AddressError.None, "https://makaw.test/"),
    ("http://makaw.test/", AddressError.NotSupported, null),
    ("127.0.0.1:3112/alpha", AddressError.None, "http://127.0.0.1:3112/alpha"),
    ("http://[::1]:3112/", AddressError.None, "http://[::1]:3112/"),
    ("localhost:tag", AddressError.Invalid, null),
    ("two words & a percent %", AddressError.None, "https://www.google.com/search?q=two%20words%20%26%20a%20percent%20%25"),
    ("https://makaw.test/a b", AddressError.Invalid, null),
    ("https://user:pass@makaw.test/", AddressError.NotSupported, null),
    ("//makaw.test/path", AddressError.Invalid, null),
    ("/storage/notes", AddressError.Invalid, null),
    (@"D:\Makaw-QA\not-browser.txt", AddressError.Invalid, null),
    ("file:///D:/Makaw-QA/not-browser.txt", AddressError.NotSupported, null),
    ("mailto:owner@example.test", AddressError.NotSupported, null),
    ("javascript:void(0)", AddressError.NotSupported, null),
    ("multi\nline", AddressError.Invalid, null),
    (new string('x', BrowserAddress.MaxLength + 1), AddressError.Invalid, null),
};
for (var i = 0; i < cases.Length; i++)
{
    var item = cases[i];
    var result = BrowserAddress.Parse(item.Input, out var parsed);
    if (result != item.Result || parsed?.AbsoluteUri != item.Destination)
        throw new Exception($"Address case {i + 1}: expected {item.Result} and {item.Destination}, got {result} and {parsed}.");
}
Console.WriteLine(JsonSerializer.Serialize(new { passed = cases.Length, total = cases.Length, scope = "Exact browser address policy through linked domain source; no network" }));
