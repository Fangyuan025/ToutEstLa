import Foundation

/// 类型筛选预设,对应 Everything 的"搜索类型"下拉(全部/音频/压缩包/文档/可执行/文件夹/图片/视频)
enum TypeFilter: String, CaseIterable {
    case everything
    case audio
    case compressed
    case document
    case executable
    case folder
    case picture
    case video

    var displayName: String {
        switch self {
        case .everything: return "全部"
        case .audio: return "音频"
        case .compressed: return "压缩包"
        case .document: return "文档"
        case .executable: return "可执行"
        case .folder: return "文件夹"
        case .picture: return "图片"
        case .video: return "视频"
        }
    }

    var extensions: [String] {
        switch self {
        case .everything, .folder:
            return []
        case .audio:
            return "aac;ac3;aif;aifc;aiff;alac;amr;au;caf;cda;dts;fla;flac;it;m1a;m2a;m3u;m4a;m4b;mid;midi;mka;mod;mp2;mp3;mpa;ogg;opus;ra;rmi;snd;spc;umx;voc;wav;wma;xm".components(separatedBy: ";")
        case .compressed:
            var base = "7z;ace;arj;bz2;cab;dmg;gz;gzip;jar;lz;lzh;lzma;pkg;rar;sit;sitx;tar;tbz2;tgz;xar;xip;xz;z;zip;zst".components(separatedBy: ";")
            for i in 0...29 { base.append(String(format: "r%02d", i)) }
            return base
        case .document:
            return "c;chm;cpp;csv;cxx;doc;docm;docx;dot;dotm;dotx;h;hpp;htm;html;hxx;ini;java;json;key;lua;m;md;mht;mhtml;mm;numbers;odp;ods;odt;pages;pdf;potm;potx;ppam;pps;ppsm;ppsx;ppt;pptm;pptx;py;rb;rtf;rtfd;sldm;sldx;swift;tex;thmx;txt;vsd;wpd;wps;wri;xlam;xls;xlsb;xlsm;xlsx;xltm;xltx;xml;yaml;yml".components(separatedBy: ";")
        case .executable:
            return "action;app;applescript;bin;command;csh;ksh;osx;scpt;sh;workflow;zsh".components(separatedBy: ";")
        case .picture:
            return "ani;bmp;gif;heic;heif;icns;ico;jpe;jpeg;jpg;pcx;png;psd;raw;svg;tga;tif;tiff;webp;wmf".components(separatedBy: ";")
        case .video:
            return "3g2;3gp;3gp2;3gpp;amv;asf;avi;bik;divx;drc;dv;evo;f4v;flc;fli;flic;flv;hdmov;ifo;ivf;m1v;m2p;m2t;m2ts;m2v;m4p;m4v;mkv;mov;mp2v;mp4;mp4v;mpe;mpeg;mpg;mpls;mpv2;mpv4;mts;ogm;ogv;qt;rm;rmvb;swf;tp;ts;vob;webm;wm;wmp;wmv".components(separatedBy: ";")
        }
    }

    /// 编译为查询节点;"全部"返回 nil
    func compile() -> QNode? {
        switch self {
        case .everything:
            return nil
        case .folder:
            return .term(CompiledTerm(kind: .folderOnly))
        default:
            let exts = extensions.map { Array($0.utf8) }
            return .term(CompiledTerm(kind: .ext(exts)))
        }
    }
}
