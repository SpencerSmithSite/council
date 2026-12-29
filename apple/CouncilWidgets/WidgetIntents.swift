import AppIntents
import CouncilShared
import WidgetKit

/// "Mark today read" on the Today widget: marks the plan's day read and logs
/// today, in the widget's own process, without opening the app, and puts the
/// waiting reminders right (`followWidgetMark`). The app hears of it
/// (`AppGroup.postChanged`) if it is running, and reads the shared plans
/// afresh when it next comes forward.
struct MarkTodayReadIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark Today’s Reading Read"
    static let isDiscoverable = false

    @Parameter(title: "Plan")
    var planID: String

    @Parameter(title: "Day")
    var day: Int

    /// The plan as the widget drew it (`ReadingPlan.revision`).
    @Parameter(title: "Revision")
    var revision: String

    /// The plan chosen for the widget when it was drawn, if one was.
    @Parameter(title: "Chosen Plan")
    var chosenPlanID: String?

    init() {}

    init(planID: String, day: Int, revision: String, chosenPlanID: String?) {
        self.planID = planID
        self.day = day
        self.revision = revision
        self.chosenPlanID = chosenPlanID
    }

    func perform() async throws -> some IntentResult {
        // Only a day actually marked counts as read: a button left on screen
        // that a new one there would no longer match marks nothing.
        if ReadingPlanStore(defaults: AppGroup.defaults)
            .markFollowed(planID, chosen: chosenPlanID, day: day, revision: revision) {
            ReadingLogStore().record()
            // Before the app is told, so that its own say on the reminders,
            // if it is running, comes last.
            await ReadingReminderScheduler.followWidgetMark()
        }
        AppGroup.postChanged()
        // The tracker's streak and dots move too, not only this widget.
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// "Show answer" and "Hide answer" on the catechism widget: turns it over in
/// place. The flag names the day, so the next question comes hidden.
struct ShowCatechismAnswerIntent: AppIntent {
    static let title: LocalizedStringResource = "Show the Catechism’s Answer"
    static let isDiscoverable = false

    @Parameter(title: "Shown")
    var shown: Bool

    init() {}

    init(shown: Bool) {
        self.shown = shown
    }

    func perform() async throws -> some IntentResult {
        WidgetFlags.setCatechismAnswerShown(shown)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKinds.catechism)
        return .result()
    }
}

/// The plan a tracker or Today widget follows, chosen when editing it.
struct SelectPlanIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Reading Plan"
    static let description = IntentDescription("Choose the reading plan this widget follows.")

    @Parameter(title: "Plan")
    var plan: PlanEntity?

    init() {}

    init(plan: PlanEntity?) {
        self.plan = plan
    }
}

/// A reading plan, as the widget's settings list it.
struct PlanEntity: AppEntity {
    let id: String
    let name: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Reading Plan"
    static let defaultQuery = PlanQuery()

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    init(_ plan: ReadingPlan) {
        id = plan.id
        name = plan.name
    }
}

struct PlanQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [PlanEntity] {
        WidgetData.plans().filter { identifiers.contains($0.id) }.map(PlanEntity.init)
    }

    func suggestedEntities() async throws -> [PlanEntity] {
        WidgetData.plans().map(PlanEntity.init)
    }

    func defaultResult() async -> PlanEntity? {
        ReadingPlan.followed(in: WidgetData.plans(), chosen: nil).map(PlanEntity.init)
    }
}
