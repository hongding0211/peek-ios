import SwiftUI

private struct Star: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for i in 0..<10 {
            let a = CGFloat(i) * .pi / 5
            let radius = r.width * (i.isMultiple(of: 2) ? 0.51 : 0.209)
            let point = CGPoint(x: r.midX + sin(a) * radius, y: r.midY - cos(a) * radius)
            if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
        }
        p.closeSubpath()
        return p
    }
}

struct StreetValue: View {
    let car: Vehicle
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var revealed = 0

    var inline = false

    var body: some View {
        Group {
            if inline {
                HStack(spacing: 12) { stars; cash }
            } else {
                VStack(alignment: .trailing, spacing: 5) { stars; cash }
            }
        }
        .task {
            if reduce || inline { revealed = car.stars; return }
            for n in 1...car.stars {
                do { try await Task.sleep(for: .milliseconds(82)) } catch { return }
                withAnimation(.spring(duration: 0.18, bounce: 0.26)) { revealed = n }
            }
        }
    }

    private var stars: some View {
        HStack(spacing: 2.5) {
            ForEach((1...6).reversed(), id: \.self) { i in
                Star()
                    .fill(i <= revealed ? .white : .black.opacity(0.55))
                    .frame(width: inline ? 14 : 20, height: inline ? 14 : 20)
                    .shadow(color: .black, radius: 0.75, y: 1)
                    .scaleEffect(revealed == i && revealed < car.stars ? 1.13 : 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("稀有度 \(car.stars) 星"))
    }

    private var cash: some View {
        HStack(spacing: 5) {
            CashCounter(amount: car.price)
            Image(systemName: "wallet.bifold.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color(red: 0.46, green: 0.86, blue: 0.46))
                .frame(width: 22, height: 22)
                .background(.black.opacity(0.8), in: Circle())
                .accessibilityHidden(true)
        }
    }
}

struct VehicleCard: View {
    let car: Vehicle
    let compact: Bool

    private var height: CGFloat { compact ? 29 : 36 }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: car.make.uppercased()).foregroundStyle(.white.opacity(0.7))
                    .font(.custom("BarlowCondensed-Bold", fixedSize: compact ? 16 : 18))
                    .frame(height: compact ? 17 : 21)
                Text(verbatim: String(format: "'%02d ", car.year % 100) + car.model.uppercased())
                    .font(.custom("BarlowCondensed-ExtraBold", fixedSize: compact ? 20 : 23))
                    .frame(height: compact ? 22 : 26)
                    .accessibilityLabel(Text(verbatim: "\(car.year) \(car.model)"))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.56)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, compact ? 6 : 8)
            .background(Color(red: 0.115, green: 0.112, blue: 0.15).opacity(0.94))
            .clipped()
            .accessibilityElement(children: .combine)
            VStack(spacing: 0) {
                row("车型", car.body)
                row("代号", car.generation)
                row("引擎", car.engine)
                row("驱动", car.driveText)
                row("马力", "\(car.power) PS")
                row("零百加速", "\(car.acceleration) s", last: true)
            }
            .padding(.vertical, 3)
            .background(.white.opacity(0.12))
            .background(.ultraThinMaterial)
        }
        .foregroundStyle(.white)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
    }

    private func row(_ title: LocalizedStringKey, _ value: String, last: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).layoutPriority(1)
            Spacer(minLength: 0)
            Text(verbatim: value.uppercased()).minimumScaleFactor(0.57)
        }
        .font(.custom("BarlowCondensed-Bold", fixedSize: compact ? 17.5 : 19.5))
        .lineLimit(1)
        .inkEdge(width: 0.8, depth: 0.3)
        .frame(height: height)
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(.white.opacity(0.19)).frame(height: 0.5) }
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
    }
}
