import Foundation

/// Type-filter presets, mirroring Everything's search-type dropdown
/// (Everything / Audio / Archives / Documents / Executables / Folders / Pictures / Video)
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
        S.filterNames[self] ?? rawValue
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

    /// Compile to a query node; "Everything" (no filter) returns nil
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
