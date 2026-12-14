import SwiftUI
import UIKit
import NativeCore
import PhotosUI

private struct MemoryEntryTarget {
    let index: Int
    let entry: [String: Any]
}

private enum MemoryScrollAnchor: Hashable {
    case deleteConfirmation
}

struct TravelMemoryView: View {
    @EnvironmentObject private var store: NativeTripStore
    let tripID: String

    @State private var date = ""
    @State private var title = ""
    @State private var bodyText = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var photoData: Data?
    @State private var stagedPhotoFileName: String?
    @State private var removePhoto = false
    @State private var editingIndex: Int?
    @State private var editingExpected: [String: Any]?
    @State private var pendingDeletion: MemoryEntryTarget?
    @State private var pendingEdit: MemoryEntryTarget?
    @State private var error: String?
    @State private var draftID = "new"
    @State private var draftPersistenceEnabled = false
    @State private var composerPresented = false
    @State private var selectedJournalDay: Int?

    private var trip: TripDocument? { store.trips.first { $0.id == tripID } }
    private var entries: [[String: Any]] { (trip?.raw["journalEntries"] as? [[String: Any]]) ?? [] }
    private var isEditing: Bool { editingIndex != nil }
    private var existingPhotoAttached: Bool {
        guard let expected = editingExpected else { return false }
        return expected["imageFileName"] is String || expected["imageDataUrl"] is String
    }
    private var canSave: Bool {
        let hasText = !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasText || photoData != nil || (isEditing && existingPhotoAttached && !removePhoto)
    }
    private var hasPendingDraft: Bool {
        isEditing || !title.isEmpty || !bodyText.isEmpty || stagedPhotoFileName != nil
    }
    private var sortedEntries: [[String: Any]] {
        entries.enumerated().sorted { left, right in
            let leftDate = left.element["date"] as? String ?? "9999-99-99"
            let rightDate = right.element["date"] as? String ?? "9999-99-99"
            if leftDate != rightDate { return leftDate < rightDate }
            let leftCreated = (left.element["createdAt"] as? NSNumber)?.doubleValue ?? 0
            let rightCreated = (right.element["createdAt"] as? NSNumber)?.doubleValue ?? 0
            if leftCreated != rightCreated { return leftCreated < rightCreated }
            return left.offset < right.offset
        }.map(\.element)
    }
    private var dayCount: Int {
        if let trip, trip.dayCount > 0 { return trip.dayCount }
        guard let trip, let start = TripDate.date(trip.startDate), let end = TripDate.date(trip.endDate) else { return 0 }
        return max(0, (TripDate.calendar.dateComponents([.day], from: start, to: end).day ?? -1) + 1)
    }
    private var visibleEntries: [[String: Any]] {
        guard let selectedJournalDay else { return sortedEntries }
        return sortedEntries.filter { dayNumber(for: $0) == selectedJournalDay }
    }
    private var durationLabel: String {
        guard let trip, let start = TripDate.date(trip.startDate),
              let end = TripDate.date(trip.endDate), end >= start else { return "일정 미정" }
        return "\((TripDate.calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1)일"
    }
    private var tripStatusLabel: String {
        guard let trip, let start = TripDate.date(trip.startDate), TripDate.date(trip.endDate) != nil else { return "일정 미정" }
        let today = localDateString(Date())
        if trip.startDate > today {
            let difference = TripDate.calendar.dateComponents([.day], from: TripDate.date(today) ?? Date(), to: start).day ?? 0
            return "\(difference)일 후 출발"
        }
        return today <= trip.endDate ? "여행 중" : "여행 종료"
    }
    private var dateSelection: Binding<Date> {
        Binding(
            get: { TripDate.date(date) ?? TripDate.date(trip?.startDate ?? "") ?? TripDate.date(localDateString(Date())) ?? Date() },
            set: { date = TripDate.string($0) }
        )
    }
    private var tripDateRange: String {
        guard let trip else { return "날짜 미정" }
        let start = trip.startDate.isEmpty ? "날짜 미정" : trip.startDate
        let end = trip.endDate.isEmpty ? (trip.startDate.isEmpty ? "날짜 미정" : trip.startDate) : trip.endDate
        return "\(start) ~ \(end)"
    }
    private var itineraryPlaceCount: Int {
        trip?.days.reduce(0) { total, day in
            total + ((day["items"] as? [[String: Any]])?.count ?? 0)
        } ?? 0
    }

    var body: some View {
        ScrollViewReader { proxy in memoryList(proxy: proxy) }
    }

    private func memoryList(proxy: ScrollViewProxy) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: TripPlotTheme.sectionSpacing) {
                albumHero
                tripSummary

                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("여행의 순간들")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(TripPlotTheme.primaryText)
                        Text("사진과 짧은 메모를 날짜별로 모아보세요.")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(TripPlotTheme.secondaryText)
                    }
                    Spacer(minLength: 8)
                    Button(action: openComposer) {
                        Label("추억 남기기", systemImage: "plus.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 10)
                            .foregroundStyle(.white)
                            .background(TripPlotRootTab.memory.accent, in: Capsule())
                    }
                    .accessibilityIdentifier("memory-open-composer")
                }

                if hasPendingDraft {
                    Button(action: openComposer) {
                        HStack(spacing: 9) {
                            Image(systemName: "pencil.line")
                                .foregroundStyle(TripPlotRootTab.memory.accent)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(isEditing ? "수정 중인 추억 이어쓰기" : "작성 중인 추억 이어쓰기")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(TripPlotTheme.primaryText)
                                Text(title.isEmpty ? "임시 저장한 내용이 있어요." : title)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(TripPlotTheme.secondaryText)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(TripPlotTheme.secondaryText)
                        }
                        .padding(13)
                        .background(TripPlotRootTab.memory.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("memory-resume-draft")
                }

                if dayCount > 0 {
                    dayFilter
                }

                if sortedEntries.isEmpty {
                    TripPlotEmptyState(
                        title: "아직 모아둔 추억이 없어요.",
                        message: "여행 중 찍은 사진이나 기억하고 싶은 순간을 남겨보세요.",
                        symbol: "camera",
                        accent: TripPlotRootTab.memory.accent,
                        actionTitle: "첫 추억 남기기",
                        action: openComposer
                    )
                } else if visibleEntries.isEmpty {
                    TripPlotEmptyState(
                        title: "선택한 날짜에는 추억이 없어요.",
                        message: "다른 날짜를 선택하거나 전체 기록을 살펴보세요.",
                        symbol: "calendar",
                        accent: TripPlotRootTab.memory.accent,
                        actionTitle: "전체 기록 보기"
                    ) { selectedJournalDay = nil }
                } else {
                    VStack(spacing: 12) {
                        ForEach(Array(visibleEntries.enumerated()), id: \.offset) { index, entry in
                            memoryCard(index: index, entry: entry) {
                                proxy.scrollTo(MemoryScrollAnchor.deleteConfirmation)
                            }
                        }
                    }
                }
                if let error {
                    Text(error)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(TripPlotTheme.danger)
                }
            }
            .padding(TripPlotTheme.pageInset)
            .padding(.bottom, 20)
        }
        .background(TripPlotTheme.background)
        .tint(TripPlotRootTab.memory.accent)
        .sheet(isPresented: $composerPresented) {
            composerSheet
        }
        .alert("작성 중인 추억을 버릴까요?", isPresented: Binding(
            get: { pendingEdit != nil }, set: { if !$0 { pendingEdit = nil } }
        ), presenting: pendingEdit) { target in
            Button("취소", role: .cancel) {}
            Button("버리고 수정", role: .destructive) {
                guard entries.indices.contains(target.index), NSDictionary(dictionary: entries[target.index]).isEqual(to: target.entry) else {
                    error = "기록이 변경되었어요. 다시 선택해주세요."
                    return
                }
                discardDraft()
                stagedPhotoFileName = nil
                beginEditing(index: target.index, entry: target.entry)
            }
        } message: { _ in
            Text("다른 추억을 수정하면 임시 저장한 글과 사진이 사라집니다.")
        }
        .task(id: tripID) {
            pendingEdit = nil
            selectedJournalDay = nil
            pendingDeletion = nil
            composerPresented = false
            clearFields(removeStagedPhoto: false)
            editingIndex = nil
            editingExpected = nil
            draftID = "new"
            error = nil
            restoreDraft()
        }
        .onChange(of: date) { _ in persistDraft() }
        .onChange(of: title) { _ in persistDraft() }
        .onChange(of: bodyText) { _ in persistDraft() }
        .onChange(of: removePhoto) { _ in persistDraft() }
        .onChange(of: stagedPhotoFileName) { _ in persistDraft() }
        .onChange(of: selectedJournalDay) { _ in pendingDeletion = nil }
    }

    private var albumHero: some View {
        TripPlotCard(padding: 18, accent: TripPlotRootTab.memory.accent) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("TRIP ALBUM")
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .tracking(1.1)
                        .foregroundStyle(TripPlotRootTab.memory.accent)
                    Text("여행일기")
                        .font(.system(size: 23, weight: .heavy))
                        .foregroundStyle(TripPlotTheme.primaryText)
                    Text(trip?.name ?? "여행")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(TripPlotTheme.secondaryText)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Text(tripStatusLabel)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(TripPlotRootTab.memory.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(TripPlotRootTab.memory.accent.opacity(0.10), in: Capsule())
            }
        }
    }

    private var tripSummary: some View {
        TripPlotCard(padding: 18, accent: TripPlotRootTab.memory.accent) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(trip.flatMap { $0.country.isEmpty ? nil : $0.country } ?? "여행지 미정")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(TripPlotTheme.primaryText)
                        Text(tripDateRange)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(TripPlotTheme.secondaryText)
                        Text("\(sortedEntries.count)개 추억")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(TripPlotRootTab.memory.accent)
                    }
                    Spacer()
                    Image(systemName: "airplane")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(TripPlotRootTab.memory.accent)
                        .padding(11)
                        .background(TripPlotRootTab.memory.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Rectangle().fill(TripPlotTheme.border).frame(height: 1)
                HStack(spacing: 16) {
                    Label(durationLabel, systemImage: "calendar")
                    Label("\(itineraryPlaceCount)개 일정 장소", systemImage: "mappin.and.ellipse")
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(TripPlotTheme.secondaryText)
            }
        }
    }

    private var dayFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                dayChip(title: "전체", value: nil)
                ForEach(1...dayCount, id: \.self) { day in
                    dayChip(title: "\(day)일차", value: day)
                }
            }
            .padding(.vertical, 1)
        }
    }

    private func dayChip(title: String, value: Int?) -> some View {
        let isSelected = selectedJournalDay == value
        return Button { selectedJournalDay = value } label: {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(isSelected ? .white : TripPlotTheme.secondaryText)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(isSelected ? TripPlotRootTab.memory.accent : TripPlotTheme.softSurface, in: Capsule())
                .overlay(Capsule().stroke(isSelected ? TripPlotRootTab.memory.accent : TripPlotTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var composerSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TripPlotSectionHeading(
                        title: isEditing ? "추억 수정" : "추억 남기기",
                        subtitle: "사진과 함께 그날의 순간을 기록해보세요."
                    )
                    TripPlotCard(accent: TripPlotRootTab.memory.accent) {
                        VStack(alignment: .leading, spacing: 16) {
                            TripPlotDateField(selection: dateSelection, title: "날짜", theme: .memory)
                                .accessibilityIdentifier("memory-date")
                            VStack(alignment: .leading, spacing: 7) {
                                Text("제목").font(.system(size: 12, weight: .bold)).foregroundStyle(TripPlotTheme.secondaryText)
                                HStack {
                                    TextField("예: 첫날 저녁, 야경이 예뻤던 순간", text: $title)
                                        .font(.system(size: 15, weight: .medium))
                                        .accessibilityIdentifier("memory-title")
                                    if !title.isEmpty {
                                        Button { title = "" } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .foregroundStyle(.secondary)
                                                .frame(width: 38, height: 44)
                                        }
                                        .accessibilityLabel("제목 지우기")
                                        .accessibilityIdentifier("memory-title-clear")
                                    }
                                }
                                    .frame(minHeight: 44)
                                    .padding(.horizontal, 12)
                                    .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(TripPlotTheme.border)
                                            .allowsHitTesting(false)
                                    }
                            }
                            VStack(alignment: .leading, spacing: 7) {
                                Text("기록").font(.system(size: 12, weight: .bold)).foregroundStyle(TripPlotTheme.secondaryText)
                                TextField("기억하고 싶은 일을 적어보세요.", text: $bodyText, axis: .vertical)
                                    .lineLimit(4...9)
                                    .font(.system(size: 14, weight: .regular))
                                    .padding(12)
                                    .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(TripPlotTheme.border)
                                            .allowsHitTesting(false)
                                    }
                                    .accessibilityIdentifier("memory-body")
                            }
                        }
                    }
                    composerPhotoCard
                    if let error {
                        Text(error).font(.system(size: 12, weight: .medium)).foregroundStyle(TripPlotTheme.danger)
                    }
                    Button(isEditing ? "변경 내용 저장" : "추억 저장") { save() }
                        .buttonStyle(TripPlotPrimaryButtonStyle(accent: TripPlotRootTab.memory.accent))
                        .disabled(!canSave)
                        .opacity(canSave ? 1 : 0.55)
                        .accessibilityIdentifier(isEditing ? "memory-edit-save" : "memory-save")
                }
                .padding(TripPlotTheme.pageInset)
            }
            .background(TripPlotTheme.background)
            .navigationTitle(isEditing ? "추억 수정" : "추억 남기기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isEditing ? "편집 취소" : "닫기") {
                        if isEditing { discardDraft(); resetForm() }
                        else { composerPresented = false }
                    }
                    .accessibilityIdentifier("memory-edit-cancel")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("저장") { save() }
                        .fontWeight(.bold)
                        .disabled(!canSave)
                        .accessibilityIdentifier(isEditing ? "memory-edit-save-toolbar" : "memory-save-toolbar")
                }
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled()
    }

    private var composerPhotoCard: some View {
        let hasExistingPhoto = isEditing && existingPhotoAttached && !removePhoto
        let accent = TripPlotRootTab.memory.accent

        return TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 10) {
                if let photoData {
                    photoPreview(data: photoData)
                } else if hasExistingPhoto {
                    if let existing = editingExpected, let image = image(for: existing) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(maxHeight: 220)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else {
                        Label("기존 사진이 첨부되어 있습니다.", systemImage: "photo")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(TripPlotTheme.secondaryText)
                    }
                }

                PhotosPicker(selection: $photoItem, matching: .images) {
                    HStack(spacing: 10) {
                        Label(photoData != nil || hasExistingPhoto ? "사진 변경" : "사진 선택", systemImage: "photo")
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(TripPlotRootTab.memory.selectedSurface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(accent.opacity(0.30))
                            .allowsHitTesting(false)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("memory-photo")
                .onChange(of: photoItem) { item in handlePhotoSelection(item) }

                if hasExistingPhoto {
                    Button("사진 제거", role: .destructive) { removePhoto = true }
                        .font(.system(size: 12, weight: .semibold))
                        .accessibilityIdentifier("memory-remove-photo")
                }

                Text("앱에서 추가한 사진은 이 기기에 저장돼요. 웹이나 다른 기기로 자동 동기화되지 않아요.")
                    .font(.footnote)
                    .foregroundStyle(TripPlotTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @MainActor
    private func handlePhotoSelection(_ item: PhotosPickerItem?) {
        Task { @MainActor in
            guard let item, let loaded = try? await item.loadTransferable(type: Data.self) else { return }
            do {
                let reference = try store.stageMemoryPhoto(loaded, tripID: tripID)
                if let previous = stagedPhotoFileName { try? store.removeMemoryPhoto(tripID: tripID, fileName: previous) }
                photoData = loaded
                stagedPhotoFileName = reference.fileName
                removePhoto = false
                persistDraft()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func memoryCard(index: Int, entry: [String: Any], revealDelete: @escaping () -> Void) -> some View {
        TripPlotCard(padding: 0, accent: TripPlotRootTab.memory.accent) {
            VStack(alignment: .leading, spacing: 0) {
                if let image = image(for: entry) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 210)
                        .clipped()
                } else if entry["imageFileName"] != nil || entry["imageDataUrl"] != nil {
                    Label("사진을 불러오지 못했어요.", systemImage: "photo")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(TripPlotTheme.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 70)
                        .background(TripPlotTheme.softSurface)
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        HStack(spacing: 7) {
                            Text(formattedDate(entry["date"] as? String))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(TripPlotRootTab.memory.accent)
                            if let day = dayNumber(for: entry) {
                                Text("· \(day)일차")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(TripPlotTheme.secondaryText)
                            }
                        }
                        Spacer()
                        Menu {
                            Button {
                                pendingDeletion = nil
                                let target = entryIndex(entry, fallback: index)
                                if editingIndex == target {
                                    composerPresented = true
                                } else if hasPendingDraft {
                                    pendingEdit = MemoryEntryTarget(index: target, entry: entry)
                                } else {
                                    beginEditing(index: target, entry: entry)
                                }
                            } label: {
                                Label("추억 수정", systemImage: "pencil")
                            }
                            .accessibilityIdentifier("memory-edit")
                            Button(role: .destructive) {
                                pendingDeletion = MemoryEntryTarget(index: entryIndex(entry, fallback: index), entry: entry)
                            } label: {
                                Label("추억 삭제", systemImage: "trash")
                            }
                            .accessibilityIdentifier("memory-delete")
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(TripPlotTheme.secondaryText)
                                .frame(width: 34, height: 30)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("추억 관리")
                    }
                    if let pendingDeletion, NSDictionary(dictionary: pendingDeletion.entry).isEqual(to: entry),
                       pendingDeletion.index == entryIndex(entry, fallback: index) {
                        deleteConfirmation
                            .id(MemoryScrollAnchor.deleteConfirmation)
                            .task {
                                await Task.yield()
                                if !Task.isCancelled { revealDelete() }
                            }
                    }
                    if let title = entry["title"] as? String, !title.isEmpty {
                        Text(title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(TripPlotTheme.primaryText)
                    }
                    if let body = entry["body"] as? String, !body.isEmpty {
                        Text(body)
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(TripPlotTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let place = entry["place"] as? [String: Any], let name = place["name"] as? String, !name.isEmpty {
                        Label(name, systemImage: "mappin.and.ellipse")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(TripPlotRootTab.memory.accent)
                    }
                }
                .padding(15)
            }
            .clipShape(RoundedRectangle(cornerRadius: TripPlotTheme.cardRadius, style: .continuous))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("memory-entry-card")
    }

    private var deleteConfirmation: some View {
        VStack(alignment: .trailing, spacing: 5) {
            Text("이 추억을 삭제할까요?")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TripPlotTheme.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 9) {
                Button("취소", role: .cancel) { pendingDeletion = nil }
                    .buttonStyle(.bordered)
                    .tint(TripPlotTheme.slate)
                Button("삭제", role: .destructive, action: confirmDeletion)
                    .buttonStyle(.borderedProminent)
                    .tint(TripPlotTheme.danger)
                    .accessibilityIdentifier("memory-delete-confirm")
            }
            .controlSize(.large)
        }
        .padding(10)
        .background(TripPlotTheme.danger.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private func confirmDeletion() {
        guard let pendingDeletion else { return }
        self.pendingDeletion = nil
        let index = entryIndex(pendingDeletion.entry, fallback: pendingDeletion.index)
        guard entries.indices.contains(index),
              NSDictionary(dictionary: pendingDeletion.entry).isEqual(to: entries[index]) else {
            error = "추억이 변경됐어요. 다시 확인해주세요."
            return
        }
        remove(index: index, entry: pendingDeletion.entry)
    }

    private func entryIndex(_ entry: [String: Any], fallback: Int) -> Int {
        if let id = entry["id"] as? String,
           let index = entries.firstIndex(where: { ($0["id"] as? String) == id }) { return index }
        if let id = entry["id"] as? NSNumber,
           let index = entries.firstIndex(where: { ($0["id"] as? NSNumber)?.intValue == id.intValue }) { return index }
        let target = NSDictionary(dictionary: entry)
        return entries.firstIndex(where: { target.isEqual(to: $0) }) ?? min(fallback, max(entries.count - 1, 0))
    }

    private func dayNumber(for entry: [String: Any]) -> Int? {
        if let place = entry["place"] as? [String: Any],
           let day = (place["day"] as? NSNumber)?.intValue, day > 0 { return day }
        guard let trip, let start = TripDate.date(trip.startDate),
              let value = entry["date"] as? String, let entryDate = TripDate.date(value), entryDate >= start,
              TripDate.date(trip.endDate).map({ entryDate <= $0 }) ?? true else { return nil }
        return (TripDate.calendar.dateComponents([.day], from: start, to: entryDate).day ?? -1) + 1
    }

    private func formattedDate(_ value: String?) -> String {
        guard let value, let date = TripDate.date(value) else { return "날짜 미정" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "M월 d일 EEEE"
        return formatter.string(from: date)
    }

    private func localDateString(_ value: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: value)
    }

    private func openComposer() {
        if date.isEmpty {
            date = trip.flatMap { $0.startDate.isEmpty ? nil : $0.startDate } ?? localDateString(Date())
        }
        composerPresented = true
    }

    private func save() {
        guard let trip else { return }
        let trimmedDate = date.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            if let editingIndex {
                guard entries.indices.contains(editingIndex), let editingExpected else {
                    error = "수정하던 기록을 찾지 못했어요. 작성한 내용은 임시 저장됩니다."
                    return
                }
                let entry = entries[editingIndex]
                var changes: [String: Any] = ["date": trimmedDate, "title": trimmedTitle, "body": trimmedBody]
                if let stagedPhotoFileName {
                    changes["imageFileName"] = stagedPhotoFileName
                    changes["imageDataUrl"] = NSNull()
                } else if let photoData {
                    let reference = try store.stageMemoryPhoto(photoData, tripID: trip.id)
                    changes["imageFileName"] = reference.fileName
                    changes["imageDataUrl"] = NSNull()
                } else if removePhoto {
                    changes["imageFileName"] = NSNull()
                    changes["imageDataUrl"] = NSNull()
                }
                try store.applyMemoryChange(
                    tripID: trip.id,
                    change: .editJournal(selector: selector(for: entry, index: editingIndex), changes: changes, expected: editingExpected)
                )
                discardDraft(preserving: stagedPhotoFileName)
            } else {
                let id = UUID().uuidString
                let now = floor(Date().timeIntervalSince1970 * 1000)
                var entry: [String: Any] = [
                    "id": id,
                    "date": trimmedDate,
                    "title": trimmedTitle,
                    "body": trimmedBody,
                    "createdAt": now,
                    "updatedAt": now
                ]
                if let stagedPhotoFileName {
                    entry["imageFileName"] = stagedPhotoFileName
                } else if let photoData {
                    entry["imageFileName"] = try store.stageMemoryPhoto(photoData, tripID: trip.id).fileName
                }
                try store.applyMemoryChange(tripID: trip.id, change: .addJournal(operationID: UUID().uuidString, entry: entry))
                discardDraft(preserving: stagedPhotoFileName)
            }
            resetForm()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func beginEditing(index: Int, entry: [String: Any]) {
        draftPersistenceEnabled = false
        if let stagedPhotoFileName { try? store.removeMemoryPhoto(tripID: tripID, fileName: stagedPhotoFileName) }
        editingIndex = index
        editingExpected = entry
        draftID = "edit:" + ((entry["id"] as? String) ?? "index-\(index)")
        date = entry["date"] as? String ?? ""
        title = entry["title"] as? String ?? ""
        bodyText = entry["body"] as? String ?? ""
        photoItem = nil
        photoData = nil
        stagedPhotoFileName = nil
        removePhoto = false
        error = nil
        composerPresented = true
        Task { @MainActor in
            draftPersistenceEnabled = true
            persistDraft()
        }
    }

    private func clearFields(removeStagedPhoto: Bool = true) {
        if removeStagedPhoto, let stagedPhotoFileName { try? store.removeMemoryPhoto(tripID: tripID, fileName: stagedPhotoFileName) }
        date = ""
        title = ""
        bodyText = ""
        photoItem = nil
        photoData = nil
        stagedPhotoFileName = nil
        removePhoto = false
    }

    private func resetForm() {
        draftPersistenceEnabled = false
        clearFields(removeStagedPhoto: false)
        editingIndex = nil
        editingExpected = nil
        draftID = "new"
        error = nil
        composerPresented = false
        Task { @MainActor in draftPersistenceEnabled = true }
    }

    private func remove(index: Int, entry: [String: Any]) {
        guard let trip else { return }
        do {
            try store.applyMemoryChange(tripID: trip.id, change: .removeJournal(selector: selector(for: entry, index: index)))
            if editingIndex == index { discardDraft() }
            if editingIndex == index { resetForm() }
            else if let editingIndex, editingIndex > index { self.editingIndex = editingIndex - 1 }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func selector(for row: [String: Any], index: Int) -> MemoryRowSelector {
        if let id = row["id"] as? String {
            return MemoryRowSelector(key: .string(id), index: nil, expected: row, expectedRows: nil)
        }
        if let number = row["id"] as? NSNumber {
            return MemoryRowSelector(key: .integer(number.intValue), index: index, expected: row, expectedRows: entries)
        }
        return MemoryRowSelector(key: nil, index: index, expected: row, expectedRows: entries)
    }

    private func image(for entry: [String: Any]) -> UIImage? {
        if let fileName = entry["imageFileName"] as? String, let data = store.memoryPhotoData(tripID: tripID, fileName: fileName) {
            return UIImage(data: data)
        }
        if let dataURL = entry["imageDataUrl"] as? String {
            let encoded = dataURL.components(separatedBy: ",").last ?? dataURL
            if let data = Data(base64Encoded: encoded) { return UIImage(data: data) }
        }
        return nil
    }

    private func restoreDraft() {
        draftPersistenceEnabled = false
        guard let draft = try? store.loadJournalDraft(tripID: tripID, draftID: "new") else {
            Task { @MainActor in draftPersistenceEnabled = true }
            return
        }
        apply(draft: draft)
        Task { @MainActor in draftPersistenceEnabled = true }
    }

    private func apply(draft: JournalEditorDraft) {
        draftID = draft.draftID
        date = draft.date
        title = draft.title
        bodyText = draft.body
        removePhoto = draft.removePhoto
        stagedPhotoFileName = draft.stagedPhotoFileName
        if let fileName = draft.stagedPhotoFileName {
            photoData = store.memoryPhotoData(tripID: tripID, fileName: fileName)
            if photoData == nil { stagedPhotoFileName = nil }
        }
        guard draft.mode == .edit, let entryID = draft.entryID,
              let index = entries.firstIndex(where: { ($0["id"] as? String) == entryID }) else { return }
        editingIndex = index
        editingExpected = entries[index]
    }

    private func persistDraft() {
        guard draftPersistenceEnabled else { return }
        let hasDraft = isEditing || !date.isEmpty || !title.isEmpty || !bodyText.isEmpty || removePhoto || stagedPhotoFileName != nil
        guard hasDraft else { return }
        let entryID = editingExpected?["id"] as? String
        let draft = JournalEditorDraft(
            tripID: tripID,
            draftID: draftID,
            mode: isEditing ? .edit : .new,
            entryID: entryID,
            date: date,
            title: title,
            body: bodyText,
            removePhoto: removePhoto,
            stagedPhotoFileName: stagedPhotoFileName,
            updatedAt: Date().timeIntervalSince1970 * 1000
        )
        do {
            try store.saveJournalDraft(draft)
            if isEditing { try store.saveJournalDraft(draft, draftIDOverride: "new") }
        }
        catch { self.error = "작성 중인 기록을 임시 저장하지 못했어요." }
    }

    private func discardDraft(preserving stagedPhotoFileName: String? = nil) {
        guard let trip else { return }
        try? store.discardJournalDraft(tripID: trip.id, draftID: draftID, preserving: stagedPhotoFileName)
    }

    @ViewBuilder
    private func photoPreview(data: Data) -> some View {
        if let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 160)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        } else {
            Label("사진을 읽을 수 없습니다.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
        }
    }
}
