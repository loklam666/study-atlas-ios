import SwiftUI
import UIKit

enum Appearance:String, CaseIterable {
    case alpine = "雪山", shore = "潮汐", night = "夜景", auto = "跟随系统", studio = "素白"
    var theme:ColorScheme? { self == .auto ? nil : (self == .night ? .dark : .light) }
    var photo:String {
        switch self {
        case .alpine,.auto: "alpine.png"
        case .night: "night.jpg"
        case .shore: "shore.png"
        case .studio: ""
        }
    }
    var glyph:String {
        switch self {
        case .alpine: "mountain.2.fill"
        case .shore: "water.waves"
        case .night: "moon.stars.fill"
        case .auto: "circle.lefthalf.filled"
        case .studio: "rectangle"
        }
    }
}
enum Density:String,CaseIterable {
    case dense = "紧凑", relaxed = "舒适", large = "大字"
    var size:DynamicTypeSize {
        switch self { case .dense:.medium; case .relaxed:.large; case .large:.xxLarge }
    }
}
enum Layout:String,CaseIterable {
    case grid = "双列", list = "单列"
    var symbol:String { self == .grid ? "square.grid.2x2" : "list.bullet" }
}
extension Color {
    static let ember = Color(red:1,green:0.325,blue:0.145)
    static let brand = Color(uiColor:UIColor { mode in
        mode.userInterfaceStyle == .dark ? UIColor(red:1,green:0.56,blue:0.40,alpha:1) :
                                          UIColor(red:0.73,green:0.189,blue:0.04,alpha:1)
    })
    static let ink = Color(uiColor:UIColor { mode in
        mode.userInterfaceStyle == .dark ? UIColor(white:0.98,alpha:1) : UIColor(red:0.095,green:0.114,blue:0.16,alpha:1)
    })
    static let mutedInk = Color(uiColor:UIColor { mode in
        mode.userInterfaceStyle == .dark ? UIColor(red:0.77,green:0.81,blue:0.88,alpha:1) :
                                          UIColor(red:0.29,green:0.33,blue:0.40,alpha:1)
    })
    static let cobalt = Color(uiColor:UIColor { mode in
        mode.userInterfaceStyle == .dark ? UIColor(red:0.53,green:0.77,blue:1,alpha:1) :
                                          UIColor(red:0.11,green:0.31,blue:0.57,alpha:1)
    })
    static let panel = Color(uiColor:UIColor { mode in
        mode.userInterfaceStyle == .dark ? UIColor(red:0.105,green:0.125,blue:0.17,alpha:1) : .white
    })
    static let line = Color.ink.opacity(0.12)
    static func level(_ name:String) -> Color {
        switch name {
        case "彩票": .purple
        case "冲刺": .brand
        case "匹配+冲刺": .indigo
        case "匹配": .cobalt
        case "匹配+保底": .teal
        case "保底": .green
        default: .mutedInk
        }
    }
    static func track(_ index:Int) -> Color {
        let values:[Color] = [.brand,.cobalt,.purple,.indigo,.teal,.pink,.brown]
        return values[max(index,0) % values.count]
    }
}
extension ChanceBand {
    var color:Color {
        switch self { case .high:.green; case .mid:.yellow; case .low:.red }
    }
    var spoken:String {
        switch self { case .high:"高于百分之七十"; case .mid:"百分之四十至七十"; case .low:"低于百分之四十" }
    }
}
struct CanvasBackground:View {
    @AppStorage("wallpaper") private var chosen = Appearance.auto
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduced
    var body:some View {
        let dark = scheme == .dark
        let actual = chosen == .auto ? (dark ? Appearance.night : .alpine) : chosen
        GeometryReader { box in
            ZStack {
                if reduced || actual == .studio {
                    Color(uiColor:.systemGroupedBackground)
                } else if let photo = UIImage(named:actual.photo) {
                    Image(uiImage:photo).resizable().scaledToFill()
                        .frame(width:box.size.width,height:box.size.height).clipped()
                    LinearGradient(colors:dark ? [.black.opacity(0.6),.black.opacity(0.28),.black.opacity(0.55)] :
                                       [.white.opacity(0.64),.white.opacity(0.16),.white.opacity(0.23)],
                                   startPoint:.top,endPoint:.bottom)
                } else {
                    LinearGradient(colors:dark ? [Color(red:0.08,green:0.11,blue:0.17),Color(red:0.07,green:0.08,blue:0.12)] :
                        [Color(red:0.94,green:0.966,blue:0.992),Color(red:0.90,green:0.925,blue:0.955)],
                                   startPoint:.topLeading,endPoint:.bottomTrailing)
                    RadialGradient(colors:[Color.ember.opacity(dark ? 0.16 : 0.23),.clear],center:UnitPoint(x:1.12,y:0.50),
                                   startRadius:20,endRadius:360)
                    RadialGradient(colors:[Color.cobalt.opacity(dark ? 0.10 : 0.21),.clear],center:UnitPoint(x:0,y:0.88),
                                   startRadius:0,endRadius:360)
                }
            }.frame(width:box.size.width,height:box.size.height)
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct Surface:ViewModifier {
    var radius:CGFloat
    var strong:Bool
    @Environment(\.accessibilityReduceTransparency) var reduced
    @Environment(\.colorScheme) var scheme
    func body(content:Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        let dark = scheme == .dark
        content
            .background {
                if reduced { shape.fill(Color.panel) }
                else {
                    if strong { shape.fill(.thinMaterial) }
                    shape.fill(LinearGradient(colors:[Color.panel.opacity(dark ? 0.89 : 0.95),
                                                      Color.panel.opacity(strong ? 0.55 : (dark ? 0.80 : 0.82))],
                                              startPoint:.topLeading,endPoint:.bottomTrailing))
                }
            }
            .overlay { shape.strokeBorder(LinearGradient(colors:[.white.opacity(dark ? 0.21 : 0.95),
                                      .white.opacity(dark ? 0.07 : 0.40),.white.opacity(dark ? 0.11 : 0.8)],
                                      startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:0.85).allowsHitTesting(false) }
            .contentShape(shape)
    }
}
extension View {
    func surface(_ radius:CGFloat = 20,strong:Bool = false) -> some View {
        modifier(Surface(radius:radius,strong:strong))
    }
    @ViewBuilder func floating() -> some View {
        if #available(iOS 26.0,*) {
            self.glassEffect(.regular.interactive(),in:.capsule)
        } else {
            self.background(.regularMaterial,in:Capsule()).overlay { Capsule().strokeBorder(.white.opacity(0.44)) }
        }
    }
    func listCanvas() -> some View { scrollContentBackground(.hidden).background { CanvasBackground() } }
    func sceneTitle(_ value:String) -> some View { navigationTitle(value).navigationBarTitleDisplayMode(.inline) }
    func invisibleLink() -> some View { buttonStyle(.plain).foregroundStyle(Color.ink) }
}
struct SolidButton:ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(Color.panel)
            .frame(maxWidth:.infinity,minHeight:48).padding(.horizontal,4)
            .background(Color.ink,in:RoundedRectangle(cornerRadius:16,style:.continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.76 : 1) : 0.44)
            .contentShape(Rectangle())
    }
}
struct Mark:View {
    var size:CGFloat = 38
    var body:some View {
        Group {
            if let logo = UIImage(named:"mark.png") {
                Image(uiImage:logo).resizable().scaledToFit()
            } else {
                Image(systemName:"graduationcap.fill").resizable().scaledToFit().foregroundStyle(Color.ember)
                    .padding(size*0.13).background(.white)
            }
        }
        .frame(width:size,height:size)
        .clipShape(RoundedRectangle(cornerRadius:size*0.248,style:.continuous))
        .overlay { RoundedRectangle(cornerRadius:size*0.248,style:.continuous).strokeBorder(Color.black.opacity(0.055)) }
        .accessibilityHidden(true)
    }
}
struct BadgeImage:View {
    @Environment(Model.self) var model
    let school:String
    var size:CGFloat = 38
    @State private var image:UIImage?
    var body:some View {
        Group {
            if let image { Image(uiImage:image).resizable().scaledToFit().padding(size*0.11) }
            else {
                let letters = model.catalog?.aliases.val(school).split(separator:" ").first.map(String.init) ?? ""
                Text(String(letters.or(String(school.prefix(1))).prefix(4))).font(.system(size:size*0.45,weight:.bold,design:.serif))
                    .lineLimit(1).minimumScaleFactor(0.55).padding(3).foregroundStyle(Color(red:0.18,green:0.28,blue:0.44))
            }
        }
        .frame(width:size,height:size)
        .background(.white,in:RoundedRectangle(cornerRadius:size*0.27))
        .overlay { RoundedRectangle(cornerRadius:size*0.27).strokeBorder(Color.black.opacity(0.075),lineWidth:0.65) }
        .task(id:school) {
            image = nil
            if let bytes = await model.library.logo(school), !Task.isCancelled { image = UIImage(data:bytes) }
        }.accessibilityHidden(true)
    }
}
struct SectionStamp:View {
    let title:String
    var note:String
    init(_ title:String,_ note:String = "") { self.title = title; self.note = note }
    var body:some View {
        HStack(alignment:.firstTextBaseline,spacing:6) {
            Text(title).font(.headline).foregroundStyle(Color.ink)
            Spacer(minLength:0)
            if !note.isEmpty { Text(note).font(.caption.weight(.medium)).foregroundStyle(Color.mutedInk) }
        }
    }
}
struct Plate<Content:View>:View {
    let title:String
    let symbol:String
    let tone:Color
    @ViewBuilder var content:Content
    init(_ title:String,_ symbol:String,tone:Color = .brand,@ViewBuilder content:() -> Content) {
        self.title = title; self.symbol = symbol; self.tone = tone; self.content = content()
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            if !title.isEmpty {
                Label {
                    Text(title).font(.headline).foregroundStyle(Color.ink)
                } icon: {
                    Image(systemName:symbol).font(.subheadline.weight(.semibold)).foregroundStyle(tone)
                }
            }
            content
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16).surface(20,strong:true)
    }
}
struct Tag:View {
    var text:String
    var tone:Color
    init(_ text:String,_ tone:Color = .brand) { self.text = text; self.tone = tone }
    var body:some View {
        Text(text).font(.caption2.weight(.semibold)).monospacedDigit()
            .foregroundStyle(tone).lineLimit(1).minimumScaleFactor(0.85)
            .padding(.horizontal,7).padding(.vertical,3).background(tone.opacity(0.092),in:Capsule())
    }
}
struct Pill:View {
    let text:String
    let active:Bool
    var tint:Color = .ink
    let tap:() -> Void
    init(_ text:String,_ active:Bool,tint:Color = .ink,action:@escaping ()->Void) {
        self.text = text; self.active = active; self.tint = tint; tap = action
    }
    var body:some View {
        Button(action:tap) {
            Text(text).font(.subheadline.weight(active ? .semibold : .medium)).fixedSize()
                .padding(.horizontal,14).frame(minHeight:32)
                .foregroundStyle(active ? Color.panel : Color.ink)
                .background(active ? tint : Color.panel.opacity(0.8),in:Capsule())
                .overlay { Capsule().strokeBorder(active ? Color.clear : .line,lineWidth:0.55) }
                .frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }
}
struct Choices:View {
    let values:[String]
    @Binding var selected:String
    var all:String = "全部"
    var tinted = false
    var body:some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:7) {
                if !all.isEmpty { Pill(all,selected.isEmpty) { selected = "" } }
                ForEach(Array(values.enumerated()),id:\.offset) { j,value in
                    Pill(value,selected == value,tint:tinted ? Color.track(j) : .ink) { selected = value }
                }
            }.padding(.horizontal,16)
        }.frame(minHeight:44)
    }
}
struct SearchBar:View {
    let hint:String
    @Binding var text:String
    var count:Int = 0
    var filter:(()->Void)?
    @FocusState private var typing:Bool
    init(_ hint:String,text:Binding<String>,count:Int = 0,filter:(()->Void)? = nil) {
        self.hint = hint; _text = text; self.count = count; self.filter = filter
    }
    var body:some View {
        HStack(spacing:8) {
            Image(systemName:"magnifyingglass").foregroundStyle(Color.mutedInk).font(.body.weight(.medium))
            TextField(hint,text:$text)
                .textInputAutocapitalization(.never).autocorrectionDisabled().font(.subheadline)
                .foregroundStyle(Color.ink).submitLabel(.search).focused($typing).onSubmit { typing = false }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName:"xmark.circle.fill").foregroundStyle(Color.mutedInk)
                        .frame(width:30,height:44).contentShape(Rectangle())
                }.accessibilityLabel("清除搜索")
            }
            if let filter {
                Divider().frame(height:18)
                Button(action:filter) {
                    HStack(spacing:3) {
                        Image(systemName:"slider.horizontal.3").font(.body.weight(.semibold))
                        if count > 0 { Text("\(count)").font(.caption.weight(.bold)) }
                    }.frame(minWidth:38,minHeight:44).contentShape(Rectangle()).foregroundStyle(count > 0 ? Color.brand : .ink)
                }.accessibilityLabel("筛选，已选 \(count) 个条件")
            }
        }.buttonStyle(.plain).padding(.leading,15).padding(.trailing,7)
            .frame(minHeight:46).surface(18,strong:true)
            .onTapGesture { typing = true }
    }
}
struct Empty:View {
    let title:String
    let symbol:String
    var hint:String
    init(_ title:String,_ symbol:String = "magnifyingglass",_ hint:String = "") {
        self.title = title; self.symbol = symbol; self.hint = hint
    }
    var body:some View {
        VStack(spacing:10) {
            Image(systemName:symbol).font(.title).foregroundStyle(Color.brand)
            Text(title).font(.headline)
            if !hint.isEmpty { Text(hint).font(.subheadline).foregroundStyle(Color.mutedInk).lineSpacing(4) }
        }.padding(.vertical,31).padding(.horizontal,18).multilineTextAlignment(.center)
            .frame(maxWidth:.infinity).surface(strong:true)
    }
}
struct KeyValue:View {
    var key:String
    var value:String
    init(_ key:String,_ value:String) { self.key = key; self.value = value }
    var body:some View {
        if !value.isEmpty {
            LabeledContent(key) {
                Text(value).foregroundStyle(Color.ink).multilineTextAlignment(.trailing).textSelection(.enabled)
            }.font(.subheadline).foregroundStyle(Color.mutedInk)
        }
    }
}
struct QuickLink:View {
    let label:String
    let url:URL
    var body:some View {
        Link(destination:url) {
            Label(label,systemImage:"arrow.up.right.square").font(.subheadline.weight(.semibold)).foregroundStyle(Color.brand)
                .frame(minHeight:36).contentShape(Rectangle())
        }
    }
}
struct RateLabel:View {
    var row:Annual
    var large = false
    var body:some View {
        if let rate = row.rate {
            let band = ChanceBand(rate)
            HStack(spacing:4) {
                Circle().fill(band.color).overlay(Circle().stroke(Color.ink.opacity(0.14),lineWidth:0.6)).frame(width:8,height:8)
                Text(percent(rate)).monospacedDigit().font(large ? .headline : .caption.weight(.semibold))
                    .foregroundStyle(Color.ink)
            }.accessibilityElement(children:.ignore)
                .accessibilityLabel(row.year + " " + row.rateLabel + " " + percent(rate) + "，" + band.spoken)
        }
    }
}
