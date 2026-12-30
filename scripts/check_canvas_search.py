"""Exercise Canvas search parsing against YouTube and YouTube Music response shapes."""
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / "Cadence/Canvas/CanvasYouTube.swift").read_text()
network_start = source.index("    private static let videoSearchClient")
network_end = source.index("    static func clips(in", network_start)
stream_start = source.index("    // MARK: - Stream")
stream_end = source.index("    // MARK: - JSON helpers", stream_start)
source = source[:network_start] + source[network_end:stream_start] + source[stream_end:]
source = source.split("// MARK: - Memo")[0]
fixture = r'''
let payload = Data(#"""
{"contents":{"items":[
  {"tracking":{"videoId":"track000001","title":"Not a row"}},
  {"videoRenderer":{"videoId":"video000001","title":{"runs":[{"text":"Alternate clip"}]},"lengthText":{"simpleText":"3:45"}}},
  {"videoRenderer":{"videoId":"video000001","title":{"simpleText":"Duplicate"}}},
  {"lockupViewModel":{"contentType":"LOCKUP_CONTENT_TYPE_PLAYLIST","contentId":"playl000001","title":"Not a video"}},
  {"lockupViewModel":{"contentType":"LOCKUP_CONTENT_TYPE_VIDEO","contentId":"video000002","metadata":{"lockupMetadataViewModel":{"title":{"content":"Another video"}}}}},
  {"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"music000001"},"flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Music catalogue clip"}]}}}],"fixedColumns":[{"duration":"1:02:11"}]}},
  {"videoRenderer":{"videoId":"video000003","title":{"simpleText":"No known duration"},"lengthText":{"simpleText":"1::2"}}}
]}}
"""#.utf8)
let response = try JSONSerialization.jsonObject(with: payload) as! [String: Any]
let clips = CanvasYouTube.clips(in: response, limit: 24)
precondition(clips.map(\.id) == ["video000001", "video000002", "music000001", "video000003"])
precondition(clips.map(\.title) == ["Alternate clip", "Another video", "Music catalogue clip", "No known duration"])
precondition(clips.first?.thumbnail?.host == "i.ytimg.com")
precondition(clips.map(\.seconds) == [225, nil, 3731, nil])
precondition(CanvasYouTube.clips(in: response, limit: 2).map(\.id) == ["video000001", "video000002"])
print("PASS: Canvas video results, Music fallback rows, deduplication, durations and limits")
'''
swift = shutil.which("swift")
if not swift:
    raise SystemExit("Swift is required to run the Canvas search checks")
with tempfile.TemporaryDirectory() as temp:
    path = Path(temp) / "main.swift"
    path.write_text(source + fixture)
    subprocess.run([swift, str(path)], check=True)
