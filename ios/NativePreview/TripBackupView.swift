import SwiftUI
import UniformTypeIdentifiers
import NativeCore

struct TripBackupView: View {
    @EnvironmentObject private var store: NativeTripStore
    @State private var importing = false
    @State private var exporting = false
    @State private var busy = false
    @State private var error: String?
    @State private var message: String?
    @State private var preview: ImportPreview?
    @State private var selectingTrip = false
    @State private var selectedTrip: String
    @State private var file = TripBackupFile(data: Data())
    @State private var filename = "trip-backup.json"
    private let accent = TripPlotRootTab.trips.accent

    private var exportTrip: TripDocument? { store.trips.first { $0.id == selectedTrip } }

    init(tripID: String = "") { _selectedTrip = State(initialValue: tripID) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: TripPlotTheme.sectionSpacing) {
                if busy { ProgressView("백업 처리 중") }
                if let error {
                    feedback(error, symbol: "exclamationmark.circle", color: TripPlotTheme.danger)
                        .accessibilityIdentifier("import-error")
                }
                if let message {
                    feedback(message, symbol: "checkmark.circle.fill", color: TripPlotTheme.teal)
                        .accessibilityIdentifier("backup-result")
                }
                if let preview { importPreview(preview) }
                importCard
                exportCard
            }
            .frame(maxWidth: 620)
            .padding(TripPlotTheme.pageInset)
            .frame(maxWidth: .infinity)
        }
        .background(TripPlotTheme.softSurface)
        .tint(accent)
        .navigationTitle("여행 백업")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $selectingTrip) {
            NavigationStack {
                BackupTripList(trips: store.trips, selectedTrip: selectedTrip) { id in
                    selectedTrip = id
                    selectingTrip = false
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("취소") { selectingTrip = false }
                    }
                }
            }
            .tint(accent)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .data]) { result in
            switch result {
            case .success(let url):
                busy = true; preview = nil
                Task {
                    do { preview = try await store.prepareImport(url: url) } catch { self.error = error.localizedDescription }
                    busy = false
                }
            case .failure(let issue): if (issue as NSError).code != NSUserCancelledError { error = issue.localizedDescription }
            }
        }
        .fileExporter(isPresented: $exporting, document: file, contentType: .json, defaultFilename: filename) { result in
            switch result {
            case .success: message = "선택한 위치에 백업을 저장했습니다."
            case .failure(let issue): if (issue as NSError).code != NSUserCancelledError { error = issue.localizedDescription }
            }
        }
    }

    private var importCard: some View {
        TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 12) {
                TripPlotCardHeading(title: "가져오기", symbol: "square.and.arrow.down", accent: accent)
                Text("웹이나 앱에서 내보낸 여행 한 건을 이 기기로 가져와요.")
                    .font(.subheadline)
                    .foregroundStyle(TripPlotTheme.secondaryText)
                Button("JSON 파일 선택", systemImage: "folder") {
                    message = nil; error = nil; importing = true
                }
                .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
                .accessibilityIdentifier("backupImport")
                .disabled(busy)
                Text("최대 20 MiB · 장소 10,000개 · 원본 파일 기기 보관")
                    .font(.footnote)
                    .foregroundStyle(TripPlotTheme.secondaryText)
            }
        }
    }

    private var exportCard: some View {
        TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 12) {
                TripPlotCardHeading(title: "내보내기", symbol: "square.and.arrow.up", accent: accent)
                Button {
                    selectingTrip = true
                } label: {
                    HStack {
                        Text("대상 여행")
                        Spacer()
                        Text(exportTrip?.displayTitle ?? "여행 선택")
                            .foregroundStyle(TripPlotTheme.secondaryText)
                            .lineLimit(2)
                        Image(systemName: "chevron.right").font(.caption)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 48)
                    .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("대상 여행")
                .accessibilityValue(exportTrip?.displayTitle ?? "여행 선택")
                .accessibilityIdentifier("backupTripSelection")
                .disabled(busy || store.trips.isEmpty)
                Button("JSON 파일로 내보내기", systemImage: "doc.badge.arrow.up", action: exportSelectedTrip)
                    .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
                    .opacity(exportTrip == nil ? 0.45 : 1)
                    .disabled(busy || exportTrip == nil)
                    .accessibilityIdentifier("backupExport")
                DisclosureGroup("백업에 포함되는 정보") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("앨범 사진과 예약 첨부 파일을 포함해 여행 한 건을 백업해요. 저장 장소 전체, 계정 정보, 공유 연결과 관리 권한은 제외돼요.")
                        Text("새 Google 검색 장소의 경우 직접 입력한 이름·메모와 장소 ID를 저장해요. 웹에서 가져올 때 장소 ID로 지도 위치를 다시 조회해요.")
                    }
                    .font(.footnote)
                    .foregroundStyle(TripPlotTheme.secondaryText)
                    .padding(.top, 8)
                }
                .font(.subheadline)
            }
        }
    }

    private func importPreview(_ preview: ImportPreview) -> some View {
        let trip = preview.candidate.trip
        let itineraryCount = trip.days.reduce(0) { $0 + ($1["items"] as? [Any] ?? []).count }
        let reserveCount = (trip.raw["reserveItems"] as? [Any] ?? []).count
        let expenseCount = (trip.raw["expenses"] as? [Any] ?? []).count
        return TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 10) {
                TripPlotCardHeading(title: "가져오기 미리보기", symbol: "doc.text.magnifyingglass", accent: accent)
                Text(trip.displayTitle).font(.title3.bold()).accessibilityIdentifier("import-preview")
                Text([trip.country, "\(trip.startDate) ~ \(trip.endDate)"].filter { !$0.isEmpty }.joined(separator: " · "))
                Text("일정 \(itineraryCount)곳 · 예비 \(reserveCount)곳 · 지출 \(expenseCount)건")
                Text(dispositionText(preview.disposition)).foregroundStyle(TripPlotTheme.secondaryText)
                if !preview.candidate.warnings.isEmpty {
                    DisclosureGroup("확인할 항목 \(preview.candidate.warnings.count)개") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(preview.candidate.warnings.prefix(100).enumerated()), id: \.offset) { _, warning in
                                Text(warning)
                            }
                            if preview.candidate.warnings.count > 100 {
                                Text("그 외 \(preview.candidate.warnings.count - 100)개 누락 항목을 보완했습니다.")
                            }
                        }
                        .padding(.top, 6)
                        .font(.footnote)
                        .foregroundStyle(TripPlotTheme.secondaryText)
                    }
                }
                Button(confirmTitle(preview.disposition)) { confirm(preview) }
                    .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
                    .accessibilityIdentifier(preview.disposition == .conflict ? "keepBothImport" : "confirmImport")
                    .disabled(busy)
                Button("취소", role: .cancel) { self.preview = nil }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .disabled(busy)
            }
            .font(.subheadline)
        }
    }

    private func feedback(_ message: String, symbol: String, color: Color) -> some View {
        TripPlotCard(accent: color) {
            Label(message, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
        }
    }

    private func exportSelectedTrip() {
        guard let trip = exportTrip else { return }
        busy = true; error = nil; message = nil
        Task {
            do {
                let data = try await store.memoryBackupData(tripID: trip.id)
                file = .init(data: data)
                filename = TripBackup.filename(trip.name)
                exporting = true
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    private func confirm(_ preview: ImportPreview) {
        busy = true; error = nil
        let decision: ImportDecision = preview.disposition == .conflict ? .keepBoth : preview.disposition == .previouslyDeleted ? .restoreDeleted : .confirmNew
        Task {
            do {
                let outcome = try await store.commitImport(preview, decision: decision)
                message = outcome.alreadyImported ? "이미 가져온 여행입니다. 이후 수정한 내용은 그대로 유지했습니다." : "여행을 기기에 저장했습니다. 내 여행에서 확인할 수 있어요."
                self.preview = nil
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
    private func confirmTitle(_ disposition: ImportDisposition) -> String {
        switch disposition { case .conflict: return "별도 여행으로 가져오기"; case .previouslyDeleted: return "새 여행으로 복원"; case .alreadyImported: return "가져온 여행 확인"; default: return "확인 후 가져오기" }
    }
    private func dispositionText(_ disposition: ImportDisposition) -> String {
        switch disposition {
        case .conflict: return "동일한 ID의 다른 여행이 있습니다. 취소하거나 별도 여행으로 보관할 수 있습니다. 기존 여행은 덮어쓰지 않습니다."
        case .previouslyDeleted: return "이전에 가져온 여행이 삭제되었습니다. 명시적으로 복원하면 새 여행으로 저장합니다."
        case .alreadyImported: return "이미 가져온 파일입니다. 여행을 중복 생성하거나 이후 수정한 내용을 덮어쓰지 않습니다."
        case .identicalExisting: return "기존 여행과 같습니다. 중복 여행 없이 가져오기 이력만 저장합니다."
        case .newTrip: return "확인하면 새 여행을 저장합니다."
        }
    }
}

private struct BackupTripList: View {
    let trips: [TripDocument]
    let selectedTrip: String
    let onSelect: (String) -> Void
    @State private var search = ""

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        List {
            if query.isEmpty {
                option("선택 안 함", id: "")
            }
            ForEach(trips.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }) { trip in
                option(trip.displayTitle, id: trip.id, dates: "\(trip.startDate) ~ \(trip.endDate)")
            }
        }
        .navigationTitle("대상 여행")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "여행 이름 검색")
    }

    private func option(_ name: String, id: String, dates: String? = nil) -> some View {
        Button {
            onSelect(id)
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(name)
                    if let dates {
                        Text(dates).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if selectedTrip == id {
                    Image(systemName: "checkmark").foregroundStyle(TripPlotRootTab.trips.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(dates ?? "")
        .accessibilityAddTraits(selectedTrip == id ? .isSelected : [])
    }
}
