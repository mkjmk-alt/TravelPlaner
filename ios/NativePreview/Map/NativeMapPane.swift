import SwiftUI
import NativeCore

struct ItineraryMapMarkers: Equatable {
    struct Label: Equatable {
        let day: Int?
        let number: Int
    }

    var labels: [ItemKey: Label] = [:]
    var highlighted: ItemKey?
}

struct NativeMapPane:View {
    let projection:MapProjection
    let command:CameraCommand?
    var routePaths: [String: [Coordinate]] = [:]
    var topInset: CGFloat = 0
    var bottomInset:CGFloat=0
    var searchPlace:MapSearchPlace?=nil
    var pinnedCoordinate:Coordinate?=nil
    var itineraryMarkers = ItineraryMapMarkers()
    var active=true
    var onSelect:(MapMarker)->Void={_ in}
    var onSelectPOI:(MapSearchPlace)->Void={_ in}
    var onLongPress:(Coordinate)->Void={_ in}
    var onTapMap: () -> Void = {}
    var initialCamera:MapCameraSnapshot?=nil
    var onCameraIdle:(MapCameraSnapshot)->Void={_ in}
    var onCameraCommandApplied: (UUID) -> Void = { _ in }
    var onCameraGesture: () -> Void = {}
    @State private var ready=false
    @State private var delayed=false
    @State private var retry=0
    @Environment(\.scenePhase) private var phase
    var body:some View {
        Group {
            if MapConfiguration.key != nil {
                ZStack(alignment:.top) {
                    GoogleMapSurface(projection:projection,command:command,routePaths:routePaths,topInset:topInset,bottomInset:bottomInset,searchPlace:searchPlace,pinnedCoordinate:pinnedCoordinate,itineraryMarkers:itineraryMarkers,active:active && phase == .active,onSelect:onSelect,onSelectPOI:onSelectPOI,onLongPress:onLongPress,onTapMap:onTapMap,onReady:{ready=true; delayed=false},initialCamera:initialCamera,onCameraIdle:onCameraIdle,onCameraCommandApplied:onCameraCommandApplied,onCameraGesture:onCameraGesture)
                        .equatable()
                        .id(retry)
                    if delayed {
                        HStack {
                            Text("지도 불러오기 지연").font(.caption)
                            Button("다시 시도") { ready=false; delayed=false; retry += 1 }
                        }.padding(8).background(.regularMaterial,in:RoundedRectangle(cornerRadius:12)).padding(8)
                    }
                }
                .task(id:"\(active)-\(phase)-\(retry)") {
                    guard active,phase == .active,!ready else { return }
                    do { try await Task.sleep(nanoseconds:15000000000) } catch { return }
                    if !ready { delayed=true }
                }
            } else {
                VStack(spacing:8) {
                    Image(systemName:"map").font(.title)
                    Text("지도 연결 준비 중").font(.headline)
                    Text("네이티브 지도 키가 필요합니다.\n일정과 저장 장소는 계속 사용할 수 있어요.")
                        .font(.caption).multilineTextAlignment(.center)
                }.padding().frame(maxWidth:.infinity,maxHeight:.infinity)
                    .background(Color.green.opacity(0.06)).accessibilityIdentifier("nativeMapUnavailable")
            }
        }.clipped()
    }
}
