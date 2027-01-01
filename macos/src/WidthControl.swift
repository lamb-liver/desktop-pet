import AppKit

// Native menu view. The slider never activates the application or opens a panel.
final class WidthControl: NSView {
    let slider = NSSlider(value:144,minValue:108,maxValue:216,target:nil,action:nil)
    let label = NSTextField(labelWithString:"")
    var changed: ((Int)->Void)?
    init(width:Int, deferred:Bool, current:Int) {
        super.init(frame:NSRect(x:0,y:0,width:254,height:62))
        let title = NSTextField(labelWithString:deferred ? "目前 \(current) pt" : "自由縮放")
        title.font = NSFont.systemFont(ofSize:12,weight:.medium)
        title.frame = NSRect(x:17,y:35,width:123,height:18)
        label.font = NSFont.monospacedDigitSystemFont(ofSize:12,weight:.medium)
        label.alignment = .right
        label.frame = NSRect(x:132,y:35,width:105,height:18)
        slider.frame = NSRect(x:14,y:7,width:226,height:24)
        slider.setAccessibilityLabel("角色大小，單位為點")
        slider.setAccessibilityHelp(deferred ? "停穩後套用，亦可從下方選單逐點調整。" : "可從下方選單逐點調整。")
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(slide(_:))
        addSubview(title); addSubview(label); addSubview(slider)
        displayWidth(width)
    }
    required init?(coder:NSCoder) { fatalError("Programmatic control") }
    private var displayedWidth: Int?
    private func displayWidth(_ requested:Int) {
        let value = min(Int(slider.maxValue), max(Int(slider.minValue), requested))
        displayedWidth = value
        slider.integerValue = value
        slider.setAccessibilityValueDescription("\(value) 點")
        label.stringValue = "\(value) pt · \(Int((Double(value)*100/144).rounded()))%"
    }
    @objc func slide(_ sender:NSSlider) {
        let value = min(Int(slider.maxValue), max(Int(slider.minValue), Int(sender.doubleValue.rounded())))
        guard displayedWidth != value else { return }
        displayWidth(value)
        changed?(value)
    }
}
