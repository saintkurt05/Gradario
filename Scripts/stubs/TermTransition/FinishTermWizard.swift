import SwiftUI
/// CONTRACT: present as a sheet. Owns its NavigationStack.
struct FinishTermWizard: View {
    var term: Term
    var body: some View { Text(term.code) }
}
