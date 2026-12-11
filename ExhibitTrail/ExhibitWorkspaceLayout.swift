import SwiftUI

enum WorkspacePanel: String, CaseIterable, Identifiable, Hashable {
    case map
    case visit

    var id: String { rawValue }
    var title: String {
        switch self {
        case .map: "Map"
        case .visit: "Visit"
        }
    }
}

struct ExhibitWorkspaceLayout<Content: View>: View {
    @Binding var selection: WorkspacePanel
    let content: Content

    init(selection: Binding<WorkspacePanel>, @ViewBuilder content: () -> Content) {
        _selection = selection
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Workspace", selection: $selection) {
                ForEach(WorkspacePanel.allCases) { panel in
                    Text(panel.title).tag(panel)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .accessibilityIdentifier("workspace.picker")
            content
        }
    }
}
