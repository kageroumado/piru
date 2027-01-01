import SwiftData
import SwiftUI

/// The next appointment: when, with whom, what to ask, and one page to bring.
///
/// The page is made on this device and shown whole before it goes anywhere.
struct AppointmentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appNavigator) private var navigator
    @Query(sort: \Appointment.date) private var appointments: [Appointment]
    @State private var pageTarget: Appointment?
    @State private var appointmentPendingDeletion: Appointment?

    private var next: Appointment? {
        let today = Calendar.current.startOfDay(for: .now)
        return appointments.first { $0.date >= today }
    }

    private var last: Appointment? {
        let today = Calendar.current.startOfDay(for: .now)
        return appointments.last { $0.date < today }
    }

    var body: some View {
        Form {
            Group {
                if let next {
                    AppointmentFields(appointment: next)
                    AppointmentQuestions(appointment: next)
                    Section {
                        Button {
                            if PiruClub.isOpen { pageTarget = next } else { navigator.present(.club(lead: .appointmentSummary)) }
                        } label: {
                            HStack {
                                Label("One-Page Summary", systemImage: "doc.text")
                                Spacer()
                                if !PiruClub.isOpen { ClubMark() }
                            }
                        }
                    } footer: {
                        Text("Includes your questions, trends, and diary entries since your last visit. You choose which sections to include.")
                            .wrappingFooter()
                    }
                    Section {
                        Button("Delete Appointment", role: .destructive) {
                            appointmentPendingDeletion = next
                        }
                        .accessibilityIdentifier("appointment.delete")
                    }
                } else {
                    Section {
                        Button("Add Appointment", systemImage: "calendar.badge.plus") { Appointments.add(in: modelContext) }
                            .accessibilityIdentifier("appointment.add")
                    } footer: {
                        Text("Keep questions for your next appointment in one place.")
                            .wrappingFooter()
                    }
                }
                if let last {
                    PastAppointmentSection(appointment: last) {
                        appointmentPendingDeletion = last
                    }
                } else {
                    Section {
                        Button("Add a Past Appointment", systemImage: "clock.arrow.circlepath") {
                            Appointments.add(daysFromNow: -28, in: modelContext)
                        }
                        .accessibilityIdentifier("appointment.addPast")
                    } footer: {
                        Text("“What Changed?” can then count from that day.")
                            .wrappingFooter()
                    }
                }
            }
            .listRowBackground(CardBackground())
        }
        #if os(macOS)
        // A Mac form's default columns style right-aligns labels into a column the
        // detail pane cuts off and centers the whole form vertically.
        .formStyle(.grouped)
        #endif
        .themedPage()
        .navigationTitle("Next Appointment")
        .inlineNavigationTitle()
        .tabAccessoryClearance()
        .confirmationDialog(
            "Delete this appointment?",
            isPresented: Binding(
                get: { appointmentPendingDeletion != nil },
                set: { if !$0 { appointmentPendingDeletion = nil } },
            ),
            titleVisibility: .visible,
            presenting: appointmentPendingDeletion,
        ) { target in
            Button("Delete Appointment", role: .destructive) {
                Appointments.delete(target, in: modelContext)
                appointmentPendingDeletion = nil
            }
            Button("Cancel", role: .cancel) {
                appointmentPendingDeletion = nil
            }
        } message: { target in
            if target.questions.isEmpty {
                Text("This removes the appointment from your Diary.")
            } else {
                Text("This removes the appointment and its ^[\(target.questions.count) saved question](inflect: true).")
            }
        }
        .sheet(item: $pageTarget) { target in
            AppointmentPageSheet(appointment: target, since: last?.date)
        }
    }
}

private struct AppointmentFields: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var appointment: Appointment

    var body: some View {
        Section {
            DatePicker("Date", selection: $appointment.date, in: Calendar.current.startOfDay(for: .now)...)
            TextField("Appointment with", text: $appointment.who)
                .accessibilityLabel("Appointment with")
                .accessibilityIdentifier("appointment.with")
        }
        .onChange(of: appointment.date) { Appointments.save(in: modelContext) }
        .modifier(SavesWhenTypingStops(text: appointment.who))
    }
}

/// Saves the journal a moment after `text` stops changing, and on leaving,
/// so typing a name saves it once rather than at every keystroke.
private struct SavesWhenTypingStops: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    let text: String

    private enum Timing {
        static let quiet: Duration = .seconds(1)
    }

    func body(content: Content) -> some View {
        content
            .task(id: text) {
                try? await Task.sleep(for: Timing.quiet)
                guard !Task.isCancelled, modelContext.hasChanges else { return }
                Appointments.save(in: modelContext)
            }
            .onDisappear {
                if modelContext.hasChanges { Appointments.save(in: modelContext) }
            }
    }
}

private struct PastAppointmentSection: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var appointment: Appointment
    let delete: () -> Void

    private var yesterday: Date {
        Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: .now)) ?? .distantPast
    }

    var body: some View {
        Section("Last Appointment") {
            DatePicker("Date", selection: $appointment.date, in: ...yesterday, displayedComponents: .date)
            TextField("Appointment with", text: $appointment.who)
                .accessibilityLabel("Last appointment with")
                .accessibilityIdentifier("appointment.past.with")
            Button("Delete", role: .destructive, action: delete)
                .accessibilityIdentifier("appointment.past.delete")
        }
        .onChange(of: appointment.date) { Appointments.save(in: modelContext) }
        .modifier(SavesWhenTypingStops(text: appointment.who))
    }
}

private struct AppointmentQuestions: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var appointment: Appointment
    @State private var draft = ""

    var body: some View {
        Section("Questions") {
            ForEach(Array(appointment.questions.enumerated()), id: \.offset) { _, question in
                Text(verbatim: question)
            }
            .onDelete { offsets in
                Appointments.removeQuestions(at: offsets, from: appointment, in: modelContext)
            }
            HStack {
                TextField("Add a question", text: $draft, axis: .vertical)
                    .onSubmit(keep)
                    .accessibilityLabel("Add a question")
                    .accessibilityIdentifier("appointment.newQuestion")
                Button(action: keep) {
                    Image(systemName: "plus.circle.fill")
                        .frame(minWidth: IconSize.touchTarget, minHeight: IconSize.touchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Add question")
                .accessibilityIdentifier("appointment.addQuestion")
            }
        }
    }

    private func keep() {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        Appointments.appendQuestion(question, to: appointment, in: modelContext)
        draft = ""
    }
}

/// What is on the page. Names of meds are on it unless switched off.
nonisolated struct AppointmentPageOptions: Equatable {
    var questions = true
    var changes = true
    var answers = true
    var routine = true
    var notes = false
    var names = true
}

private struct AppointmentPageSheet: View {
    let appointment: Appointment
    let since: Date?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var model = DiaryReviewModel()
    @State private var options = AppointmentPageOptions()
    @State private var file: URL?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.xxl) {
                    if let review = model.review {
                        AppointmentPage(appointment: AppointmentPage.Visit(appointment), since: since, review: review, options: options)
                            .frame(width: AppointmentPage.width)
                            .scaleEffect(Metrics.scale, anchor: .top)
                            .frame(width: AppointmentPage.width * Metrics.scale, height: AppointmentPage.height * Metrics.scale, alignment: .top)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.CornerRadius.inner))
                            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                    }
                    VStack(spacing: Spacing.lg) {
                        Toggle("Questions", isOn: $options.questions)
                        Toggle("Changes in Your Routine", isOn: $options.changes)
                        Toggle("Answers", isOn: $options.answers)
                        Toggle("Routine", isOn: $options.routine)
                        Toggle("Your Notes", isOn: $options.notes)
                        Toggle("Names of Meds", isOn: $options.names)
                    }
                    .padding(Spacing.xxl)
                    .themeCard()
                }
                .padding(Spacing.xxl)
            }
            .themedPage()
            .navigationTitle("One-Page Summary")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if let file { ShareLink(item: file) }
                }
            }
        }
        .task {
            await SubstanceStore.loaded()
            await model.load(days: DiaryReviewRange.appointment.days(since: since), container: modelContext.container)
            write()
        }
        .onChange(of: options) { write() }
    }

    private enum Metrics {
        static let scale: CGFloat = 0.58
    }

    private func write() {
        guard let review = model.review else { return }
        let page = AppointmentPage(appointment: AppointmentPage.Visit(appointment), since: since, review: review, options: options)
        file = page.pdf()
    }
}

/// The page itself, A4, black on white whatever the app is wearing.
struct AppointmentPage: View {
    struct Visit {
        let date: Date
        let who: String
        let questions: [String]

        init(_ appointment: Appointment) {
            (date, who, questions) = (appointment.date, appointment.who, appointment.questions)
        }
    }

    let appointment: Visit
    let since: Date?
    let review: DiaryReview
    let options: AppointmentPageOptions

    static let width: CGFloat = 595
    static let height: CGFloat = 842
    private static let mostNotes = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Since my last appointment").font(.system(size: 24, weight: .bold))
                HStack(spacing: 6) {
                    if let first = review.now.first.flatMap({ Diary.day(for: $0) }) {
                        Text(verbatim: "\(first.formatted(date: .abbreviated, time: .omitted)) – \(Date.now.formatted(date: .abbreviated, time: .omitted))")
                    }
                    if !appointment.who.isEmpty { Text(verbatim: "· \(appointment.who)") }
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            if options.questions, !appointment.questions.isEmpty {
                part("I would like to ask") {
                    ForEach(Array(appointment.questions.prefix(8).enumerated()), id: \.offset) { index, question in
                        Text(verbatim: "\(index + 1).  \(question)").font(.system(size: 13))
                    }
                }
            }
            if options.changes, !review.doseChanges.isEmpty {
                part("What changed") {
                    ForEach(review.doseChanges.prefix(6)) { change in
                        HStack {
                            Text(verbatim: options.names ? (SubstanceLibrary.lookup(change.substance)?.displayTitle ?? change.substance) : String(localized: "Medication"))
                            Spacer()
                            Text(verbatim: "\(change.from) → \(change.to)")
                            if let day = Diary.day(for: change.key) { Text(day, format: .dateTime.month(.abbreviated).day()).foregroundStyle(.secondary) }
                        }
                        .font(.system(size: 12))
                    }
                }
            }
            if options.answers, !review.rows.isEmpty {
                part("Daily ratings (1–5)") {
                    ForEach(review.rows) { row in
                        HStack(spacing: 14) {
                            Text(row.question.title).font(.system(size: 12)).frame(width: 96, alignment: .leading)
                            strip(row)
                            Text(summary(row)).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 150, alignment: .trailing)
                        }
                    }
                }
            }
            if options.routine, review.routineNow.total > 0 {
                part("Routine") {
                    Text("\(review.routineNow.taken) taken · \(review.routineNow.skipped) skipped · \(review.routineNow.missed) missed").font(.system(size: 12))
                }
            }
            if options.notes, !review.notes.isEmpty {
                part("Notes") {
                    ForEach(review.notes.suffix(Self.mostNotes), id: \.key) { note in
                        HStack(alignment: .firstTextBaseline) {
                            if let day = Diary.day(for: note.key) {
                                Text(day, format: .dateTime.month(.abbreviated).day()).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                            }
                            Text(verbatim: note.note).lineLimit(2)
                        }
                        .font(.system(size: 11))
                    }
                }
            }
            Spacer(minLength: 0)
            Text("Self-reported in Piru. Counts of my own answers, not a measurement and not medical advice.")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
        .padding(44)
        .frame(width: Self.width, height: Self.height, alignment: .top)
        .background(.white)
        .foregroundStyle(.black)
        .environment(\.colorScheme, .light)
    }

    private func part(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 14, weight: .semibold))
            content()
        }
    }

    /// A tick a day at the height of its answer; a day without one is a gap.
    private func strip(_ row: DiaryReview.Row) -> some View {
        let values = Dictionary(uniqueKeysWithValues: row.now.values.map { ($0.key, $0.value) })
        return Canvas { context, size in
            let step = size.width / CGFloat(max(1, review.now.count))
            for (index, key) in review.now.enumerated() {
                guard let value = values[key] else { continue }
                let height = size.height * CGFloat(value) / 5
                let bar = CGRect(x: CGFloat(index) * step + step * 0.15, y: size.height - height, width: max(1, step * 0.7), height: height)
                context.fill(Path(roundedRect: bar, cornerRadius: min(2, step * 0.3)), with: .color(.black.opacity(0.65)))
            }
            context.fill(Path(CGRect(x: 0, y: size.height - 0.5, width: size.width, height: 0.5)), with: .color(.black.opacity(0.4)))
        }
        .frame(height: 26)
    }

    private func summary(_ row: DiaryReview.Row) -> LocalizedStringKey {
        guard let median = row.now.median else { return "No answers" }
        return switch row.change {
        case .higher: "Median \(median.formatted()), higher than before"
        case .lower: "Median \(median.formatted()), lower than before"
        case .same: "Median \(median.formatted()), about the same"
        case .tooFew: "Median \(median.formatted()), entries: \(row.now.values.count)"
        }
    }

    /// Writes the page as a PDF in the temporary folder.
    func pdf() -> URL? {
        let url = FileManager.default.temporaryDirectory.appending(path: "Appointment.pdf")
        var box = CGRect(x: 0, y: 0, width: Self.width, height: Self.height)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return nil }
        let renderer = ImageRenderer(content: self)
        renderer.render { _, draw in
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
            context.closePDF()
        }
        return url
    }
}
