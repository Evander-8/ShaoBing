import SwiftUI

struct QuietHoursSettings: View {
    @AppStorage(QuietHours.enabledKey) private var enabled = false
    @AppStorage(QuietHours.startKey) private var start = QuietHours.defaultStart
    @AppStorage(QuietHours.endKey) private var end = QuietHours.defaultEnd

    var body: some View {
        Section {
            Toggle("定时免打扰", isOn: $enabled)
            if enabled {
                DatePicker("开始时间", selection: time($start), displayedComponents: .hourAndMinute)
                DatePicker("结束时间", selection: time($end), displayedComponents: .hourAndMinute)
            }
        } header: {
            Text("免打扰")
        } footer: {
            if enabled {
                Text(start == end ? "起止时间相同，全天仅更新角标。" : "按设备本地时间生效，可跨午夜。时段内仅更新角标，保留站内未读。")
            }
        }
    }

    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding {
            let value = minutes.wrappedValue
            return Calendar.current.date(bySettingHour: value / 60, minute: value % 60, second: 0, of: .now) ?? .now
        } set: { date in
            minutes.wrappedValue = QuietHours.minute(of: date)
        }
    }
}
