<p align="center">
  <img src="./Images/wordmark.svg" alt="Stinsen">
</p>

[![Swift](https://img.shields.io/static/v1.svg?label=swift&message=6.1%2B%20(Swift%205%20mode)&color=FA7343&logo=swift&style=flat-square)](#requirements)
[![Platform](https://img.shields.io/static/v1.svg?label=platform&message=iOS%2015%2B&logo=apple&style=flat-square)](https://apple.com)
[![License](https://img.shields.io/static/v1.svg?label=license&message=MIT&color=blue&style=flat-square)](./LICENSE)

An implementation of the Coordinator pattern where **UIKit owns navigation and SwiftUI is
a first-class citizen on top of it**. Screens can be `UIViewController`s or SwiftUI
views, in the same stack, and the app can be hosted from either runtime.

> **This is a fork.** Upstream [rundfunk47/stinsen](https://github.com/rundfunk47/stinsen)
> is 100% SwiftUI and cross-platform. This fork moved the transition engine to UIKit and
> is iOS-only. See [Differences from upstream](#differences-from-upstream-) and
> [Moving from 2.x](#moving-from-2x-) before migrating.

# Why? 🤔

Routing is hard to do elegantly in a large app: `NavigationLink` lives in the view layer,
there is no clear concept of a flow or a route, and views end up knowing about every other
view they can reach. The Coordinator pattern — presented to the iOS community by Soroush
Khanlou at NSSpain in 2015 — moves that responsibility up, out of the view.

The specific bet this fork makes is about *who owns the navigation stack*. UIKit already
knows the order of the screens on screen, owns their lifetimes, and provides
`popToViewController(_:)`. A coordinator that keeps its own parallel array of screens has
a second opinion about all three, and the two disagree whenever anything happens that the
coordinator did not initiate — a back swipe, a sheet dragged down, a system flow, or any
code outside the coordinator closing a view controller.

So the stack is not kept. It is read back from UIKit on every operation. What the
coordinator retains is the one thing UIKit cannot know: **which route produced a screen**.

# What is a Coordinator? 🤷🏽‍♂️

Normally the view has to add other views to the navigation stack itself. That couples the
views together — a view must know in advance everything it can navigate to — and puts it
in violation of the single-responsibility principle. A coordinator takes that job.

# Getting started 👩🏼‍🏫

## Defining a coordinator

```swift
final class UnauthenticatedCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack(initial: \UnauthenticatedCoordinator.start)

    @Root var start = makeStart
    @Route(.modal) var forgotPassword = makeForgotPassword
    @Route(.push) var registration = makeRegistration

    func makeRegistration() -> RegistrationCoordinator {
        RegistrationCoordinator()
    }

    @ViewBuilder func makeForgotPassword() -> some View {
        ForgotPasswordScreen()
    }

    @ViewBuilder func makeStart() -> some View {
        LoginScreen()
    }
}
```

`@Route` declares a route and the transition it performs; the value on the right is the
factory run when routing, returning either a view or another coordinator. `@Root` is a
route that is neither pushed nor presented: it becomes the coordinator's root — the first
screen, or the one `root(_:)` switches to. It can take an `AnyTransition` (and a `zOrder:`)
for that switch.

Two `Coordinatable` protocols cover the standard cases:

* `NavigationCoordinatable` — navigational flows.
* `TabCoordinatable` — tabs.

Plus two coordinators you can use directly: `ViewWrapperCoordinator` wraps a coordinator's
view in another view, and `NavigationViewCoordinator` is a subclass of it that wraps in a
`NavigationView`.

## Showing the coordinator

From UIKit:

```swift
// SceneDelegate
window.rootViewController = MainCoordinator().viewController()

// or, when the coordinator's routes include .push and nothing else provides navigation:
window.rootViewController = MainCoordinator().navigationController()
```

`viewController()` returns a UIKit container that is also the coordinator's navigation
anchor. Its active root is installed as a direct child: a SwiftUI root crosses through one
`UIHostingController`, while a `UIViewController` root stays the app's original controller.
No SwiftUI render or layout pass is required to discover the UIKit anchor.

SwiftUI-to-SwiftUI root changes stay inside that one hosting controller, retaining their
SwiftUI transaction and `AnyTransition`. A switch that crosses into or out of a native
view-controller root is a UIKit boundary and uses the container transition instead.

From SwiftUI:

```swift
struct StinsenApp: App {
    var body: some Scene {
        WindowGroup {
            MainCoordinator().view()
        }
    }
}
```

Both are supported and exercised by the same UI test suite, run twice. Stinsen can power
your whole app or part of it; ordinary `NavigationLink`s and sheets still work inside
views it manages.

The SwiftUI entry remains a different rendering path on purpose. `view()` composes
SwiftUI roots in the surrounding SwiftUI tree, so transactions, environment and size
animations are not routed through an extra hosting controller. A coordinator-local
background controller supplies its UIKit navigation anchor; this also works when the
surrounding `UIHostingController` was built by the app rather than by Stinsen.

## Navigating

Routing happens on the coordinator. Give the view what it needs to *ask* — a closure, or
the coordinator itself — rather than making the view do the navigating:

```swift
struct TodosScreen: View {
    let createTodoTapped: () -> Void

    var body: some View {
        List { /* ... */ }
            .navigationBarItems(
                trailing: Button(
                    action: createTodoTapped,
                    label: { Image(systemName: "doc.badge.plus") }
                )
            )
    }
}

// in the coordinator's factory
@ViewBuilder func makeTodos() -> some View {
    TodosScreen(createTodoTapped: { [weak self] in self?.route(to: \.createTodo) })
}
```

> **Why not an `@EnvironmentObject` router?** Because it cannot reach: each screen is its
> own `UIHostingController`, and the SwiftUI environment does not cross that boundary.
> Upstream's `RouterStore` was a global registry working around exactly this, and it is
> gone. A view that receives what it needs is also the coordinator pattern working as
> intended.

Routing without declaring a route first — the recommended style for new code — builds the
screen at the call site:

```swift
coordinator.route(.push, to: ProductView(id: 42))
coordinator.route(.modal, to: FilterViewController())        // a UIViewController
coordinator.route(.push, to: ReviewListView(), id: "reviews") // named, so you can return to it
coordinator.route(.modal, to: CheckoutCoordinator())
```

Operations on a `NavigationCoordinatable`:

| | |
|---|---|
| `route(to:)` / `route(_:to:)` | Open a screen. |
| `popLast()` | Close the top screen. Push or modal — the same call for both. |
| `popToRoot()` | Close everything. Crosses presentation boundaries. |
| `popTo(id:)` | Return to a screen opened with `route(_:to:id:)`. The **nearest** match. |
| `focusFirst(_:)` | Find the **first** screen matching a declared route and close everything above it. Throws `FocusError.routeNotFound` when no screen matches. |
| `root(_:)` | Change the root. Closes the screens the outgoing root had open. |
| `hasRoot(_:)` | For a coordinator root, that coordinator if its route is the one rooted, else `nil`. For a view or view-controller root, whether its route is the one rooted. |
| `dismissCoordinator()` | Ask the parent to close this whole coordinator. |

Routes are key paths, so a coordinator can only be asked for the routes it declares. A
declared route (`@Route` or `@Root`) whose factory returns a coordinator hands that
coordinator back as an `AnyCoordinator` — from `route(to:)`, `root(_:)`, `focusFirst(_:)`
and `hasRoot(_:)` alike — so call `unwrap(_:)` to get back to its own routes:

```swift
coordinator.route(to: \.checkout)               // an AnyCoordinator
    .unwrap(CheckoutCoordinator.self)?          // CheckoutCoordinator?
    .route(to: \.payment)
```

`route(_:to:)` with a coordinator instance returns that instance's own type, and so do the
routes of a `TabCoordinatable`.

# UIKit and SwiftUI 🧩

Any screen can be either. A stack can alternate freely.

```swift
coordinator.route(.push, to: ProductViewController(id: 42))   // UIKit
coordinator.route(.push, to: ReviewsView())                   // SwiftUI
coordinator.popToRoot()                                       // closes both
```

A view controller you supply is presented **as it is** — not wrapped, not subclassed, still
the object you are holding a reference to — and gets the same lifecycle callbacks, the same
place in `popLast()` / `popToRoot()` / `popTo(id:)`, and the same behaviour when something
outside the coordinator closes it. A navigation, tab, split or page view controller you
built is the exception to the lifecycle callbacks (see [Limits](#limits)).

One thing *is* added: an invisible child view controller, which is how appearance callbacks
for a screen the library did not build are observed at all (UIKit forwards them to
children). It has a zero-sized hidden view, takes no touches, and is the only alternative to
swizzling your class. It shows up in `children`, so code that reassigns containment can
remove it by accident — that is noticed and repaired, with a DEBUG log saying so. Which
screens are on the stack is always read from UIKit, never from it, but it does more than
report lifecycle: right after a push UIKit often has no transition to ask about yet, and
then the coordinator learns that the push is over from the child's `didAppear`. It is not
added to a `UINavigationController`, `UITabBarController`, `UISplitViewController` or
`UIPageViewController` you built, because those show their children as screens — which is
why such a container gets no appearance callbacks, and why, when UIKit has no transition to
ask about for a push onto one, the next route waits for the 3-second bound described under
[Current behaviour, may change](#current-behaviour-may-change).

**One known consequence.** Adding it loads your view controller's view, which means
`viewDidLoad` runs a step earlier than plain UIKit would run it — before the screen has been
pushed. Anything in `viewDidLoad` that reads the surroundings sees them empty:

```swift
override func viewDidLoad() {
    super.viewDidLoad()
    navigationController?.setNavigationBarHidden(true, animated: false)  // nil here
}
```

Move that to `viewWillAppear`, which runs at the normal time and is where a navigation bar
is usually configured anyway. `navigationItem` is unaffected — it belongs to your screen, not
to the navigation controller — and so is everything that does not reach outside itself.

That includes a `UIHostingController` you built yourself, which is how SwiftUI content
gets an environment across a screen boundary:

```swift
let screen = UIHostingController(
    rootView: ProductView(id: 42).environmentObject(theme)
)
coordinator.route(.push, to: screen)
```

Roots and tabs work the same way:

```swift
final class MainCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack(initial: \MainCoordinator.login)

    @Root var login = makeLoginViewController      // -> UIViewController
    @Root var home  = makeHomeScreen               // -> some View
}

final class AppTabCoordinator: TabCoordinatable {
    let child = TabChild(startingItems: [\AppTabCoordinator.todos])

    // Declared for both hosts. A SwiftUI view cannot be turned into a UITabBarItem, so
    // a coordinator that wants to be hostable either way says both.
    @Route(tabItem: makeTodosTab, tabBarItem: makeTodosBarItem)
    var todos = makeTodos
}

// a real UITabBarController
let tabBarController = appTabCoordinator.viewController()
window.rootViewController = tabBarController

// or a SwiftUI TabView
let rootView = appTabCoordinator.view()
let hostingController = UIHostingController(rootView: rootView)
```

That choice follows the runtime doing the presenting, not just the entry point. Routing to a
coordinator with `.push`, `.modal` or `.fullScreen` puts up *its* view controller — so a tab
coordinator opened as a screen is a real `UITabBarController` there too, with tab bar items
to configure and a delegate to hook, rather than a `TabView` hosted inside it.

# Lifecycle 🔄

Coordinators can opt in to hearing about their screens. Every requirement has a no-op
default, so conforming costs nothing.

```swift
extension TodosCoordinator: CoordinatorLifecycleAware {
    func screenDidAppear(_ route: RouteKey, viewController: UIViewController, animated: Bool) {
        analytics.track(screen: route)
    }

    func screenDidDisappear(_ route: RouteKey, viewController: UIViewController,
                            reason: ScreenDisappearReason) {
        guard reason.isClosed else { return }   // .covered means it is still on the stack
        cancelInFlightRequests(for: viewController)
    }
}
```

`viewController` is passed alongside `route` because the route alone cannot say *which*
screen this is — drilling from one product detail into another gives both the same route.
The view controller is the occurrence identity.

`ScreenDisappearReason` is `.popped`, `.dismissed`, `.covered` or `.detached`. Use
`isClosed` rather than enumerating: which of the three "closed" reasons you get depends on
where the screen was. The top screen reports `.popped` or `.dismissed`; one that was
already covered reports `.detached`, because UIKit sent its disappearance when it was
covered and sends nothing more when it is finally removed.

## What is guaranteed

| | |
|---|---|
| `onDismiss` on `route(_:to:onDismiss:)` | **Exactly once**, whichever path closed the screen. The coordinator runs it when it drops the screen rather than waiting to be told. |
| The completion of a close | The `action` passed to `popLast(_:)`, `popTo(id:_:)`, `popToRoot(_:)` or `dismissCoordinator(_:)` runs on the main actor, **at most once**, and always after the call has returned. A close that is accepted runs it **once, after the closing transition has ended** — even if that transition is cancelled, so it says the request is over, not that the screen is gone. The `onDismiss` of the screens that were closed runs before it. It does **not** run when `popTo(id:)` returns `false`, when a coordinator that is already closed or closing is asked to close again, or when `popLast` / `popToRoot` is called again while an earlier `popLast` / `popToRoot` is still under way and has already taken everything this call would close. `popLast` / `popToRoot` with nothing to close run it once, after returning. |
| A new root closes the old root's screens | `root(_:)` closes every screen opened under the outgoing root — this coordinator's and its child coordinators', all the way down — without animating them. If any of those coordinators has a transition in flight, the call runs their `onDismiss` closures at once, and takes the screens down and puts the new root in when the transitions end. |
| `CoordinatorLifecycleAware` | **Observations.** Reported when UIKit says so, and they inherit UIKit's silences. |
| The stack matching what is on screen | Membership is derived from UIKit on every operation, so it is correct even after a close the coordinator did not initiate. |
| One transition at a time, per coordinator | Within one coordinator, a route waits for the one before it to finish. Separate coordinators keep separate queues, but a route also waits while the screen it would be shown from is still in a UIKit transition — whoever started it. The wait is bounded, so one transition that never reports its end cannot hold the queue for ever; how long the bound is, and what happens at its end, is under [Current behaviour, may change](#current-behaviour-may-change). |
| A waiting route arrives or visibly fails | A screen that never gets on screen is removed, its `onDismiss` runs once, `CoordinatorLifecycleAware.screenDidFailToAppear(_:reason:)` is called, and a fault is written to the log (`subsystem: Stinsen`, `category: presentation`) — in both release and DEBUG builds. DEBUG also asserts on structural failures (`.noNavigationContainer`, `.notOnScreenAfterPresent`); `.timedOut` logs without asserting. The queue then moves on. |
| A push goes onto the navigation container the core chose | A push-shaped presentation (the built-in `.push`, or `AnyPresentationType(make:push:dismiss:)`) is handed the `UINavigationController` that the frontmost screen sits in or holds. If there is none — the frontmost screen is a modal that is not inside a navigation controller — its closure is **not called**, the failure is reported as above with the reason `.noNavigationContainer` (one run loop turn after the `route(...)` call returns), and `onDismiss` still runs **exactly once**. |
| View controllers you pass in | **Not wrapped or subclassed**: the object you routed to is the one on screen. One thing is attached — the invisible lifecycle child described under [UIKit and SwiftUI](#uikit-and-swiftui-); what that does to `viewDidLoad` is under [Current behaviour, may change](#current-behaviour-may-change). A navigation, tab, split or page view controller you built gets nothing attached. |
| Navigation outside the coordinator | **Tolerated.** `.sheet`, a `NavigationLink` without its own stack, `@Environment(\.dismiss)` and swipe-back all change UIKit, and Stinsen reads UIKit back. On a navigation controller Stinsen created, pushes and pops are picked up as they happen. On one your app or library created, they are picked up at the next coordinator operation or lifecycle signal. Stinsen knows such a screen is there and where it sits, but not which route it is, so it is not a target for `popTo`. |

`onDismiss` says *the coordinator is no longer showing this screen*, which is not quite the
same as *the animation has finished*. It runs synchronously when the screen is dropped:
immediately for a close the coordinator performed, and on the next operation or lifecycle
signal for one it did not — which is as soon as it can be, since nothing announces a screen
that was already hidden when something else removed it. It also runs for a screen that was
recorded but never got as far as being presented, because that screen is equally not being
shown. For "the transition is over", use the completion on `popLast(_:)` / `popToRoot(_:)`.

When a close's transition "ended" is approximate on two paths, and may change: a close that
goes through SwiftUI's dismiss runs `action` a run loop turn after the dismissal was asked
for (and after any UIKit transition under the coordinator), and a transition that reports
nothing is cut off after 3 seconds ([current value, may change](#current-behaviour-may-change)) and `action` runs then. Not specified at all — do not
rely on what `action` does: closing a coordinator that is not one of its parent's screens or
that has neither a screen nor a parent, closing a child of a `TabCoordinatable`, and
releasing the coordinator before the transition ends.

Lifecycle is silent for a screen inside a container that does not forward appearance
callbacks — which every UIKit container does, `UITabBarController` and
`UINavigationController` included. A DEBUG log says so when it happens. Navigation is
unaffected: liveness comes from UIKit, not from the lifecycle callbacks — a screen that
went up without announcing itself is still recognised as being up, and still closes.

## Current behaviour, may change

What the library does today, written down so you are not surprised by it. These are not
guarantees: a later 3.x release may change them, and code that works only because of one of
them can stop working.

| | |
|---|---|
| The 3-second bound on a transition | If a transition never reports that it ended, the queue is released **3 seconds** later and the next route goes on. A route whose screen is still not on screen 3 seconds after its presentation was started is declared failed. A route that waits because the screen it would be shown from is in a UIKit transition someone else started is not started at all if that transition has still not ended after 3 seconds: it fails with `.timedOut`, as above. **In a release build, releasing the queue is silent** — nothing is logged and nothing is called; only a DEBUG build prints a line saying the transition never reported. (A screen that is still not on screen when the 3 seconds are up is a failure, and that is logged as described above in both builds.) The length is fixed today and may become something you can set. |
| `viewDidLoad` runs early on a screen you supply | Attaching the invisible lifecycle child loads the view controller's view, so its `viewDidLoad` runs before the push. See the note under [UIKit and SwiftUI](#uikit-and-swiftui-). A later version may observe appearance some other way, and `viewDidLoad` would then run when UIKit would run it. Do not write code that needs it to run early, or that needs it to run late. |

## Limits

| | |
|---|---|
| A container you built, routed to | A `UINavigationController`, `UITabBarController`, `UISplitViewController` or `UIPageViewController` your app built and passed to `route(_:to:)` gets **none** of the four will/did appearance callbacks for itself. Its `onDismiss` runs and `screenDidFailToAppear` is delivered as for any route. The screens inside it are yours to watch; to get callbacks for one, route to that screen instead. Containers the library builds (`navigationController()`, a tab coordinator's `viewController()`) report as usual. |
| Selecting a tab that is not there | `selectTab(_:)` or setting `child.activeTab` to an index that names no tab, or before the tabs exist, is ignored: the selection stays where it was, and the misuse is logged (no DEBUG assertion). `focusFirst(_:)` on a `TabCoordinatable` with a route that is not one of its tabs — a route it declares but left out of `startingItems` too — **throws** `FocusError.routeNotFound` and leaves the selection where it was. |
| The DEBUG leak check | In DEBUG builds, a coordinator that Stinsen let go of — by `dismissCoordinator()`, `popLast()`, `popToRoot()`, the back button or back swipe, a modal dragged down or dismissed, or a root switch, including every coordinator beneath it — and that is still in memory 2 seconds later is reported. The console gets one line: the coordinator's type, why it closed (`popped`, `dismissed`, `detached`, a `ScreenPresentationFailure` case, or `replaced` for a root switch), and the coordinator and route that opened it. A "Memory Leak Detected" alert is also shown, in a window of its own, above the app's windows and not key, so it is not part of the app's presentation chain and routes are not presented from it; several stack. To keep the console line and drop the alert, set `CoordinatorMemoryLeakDetector.showsAlert = false` (on the main actor, for example at launch). Release builds have no check, no line and no alert, and the setting does nothing there. |

# Advanced usage 👩🏾‍🔬

## Custom presentations

`.push`, `.modal` and `.fullScreen` are built in. Anything else is three closures:

```swift
static let overlay = AnyPresentationType(
    make: { content, dismiss in HeroViewController(rootView: content, onDismiss: dismiss) },
    present: { parent, vc in parent.addChild(vc); /* ... */ },
    dismiss: { vc, context in
        // Reverse the hero animation with context.animated, then remove the view controller.
    }
)

coordinator.route(Self.overlay, to: ProductView(id: 42))
```

The `PresentationContext` handed to `dismiss` lets the close match the coordinator's
transition: replacing the root passes `context.animated == false`; a normal `popLast` passes
`true`.

A presentation that pushes says so with `push:` instead of `present:`. The closure is handed
the navigation controller to push onto, so there is nothing to look up, and when there is
none it is not called:

```swift
static let slide = AnyPresentationType(
    make: { content, dismiss in SlideViewController(rootView: content, onDismiss: dismiss) },
    push: { navigation, vc in navigation.pushViewController(vc, animated: true) },
    dismiss: { vc, context in vc.navigationController?.popViewController(animated: context.animated) }
)
```

`present:` keeps its meaning: it is handed the frontmost screen, whatever that is. Construct push-shaped presentations directly with `AnyPresentationType(make:push:dismiss:)`; `UIKitPresentation`'s initialisers are deprecated (see [Moving from 2.x](#moving-from-2x-)).

When you omit `dismiss:` with any `present:` form (with or without the `PresentationContext`), the default dismiss pops when the screen's navigation controller holds more than one view controller (`viewControllers.count > 1`, changed from `> 2` in 2.x), so a pushed screen one level deep closes with `popViewController`; otherwise it dismisses.

Teardown always goes through your `dismiss` closure, so a reverse animation or your own
cleanup is never skipped — including when a `PresentationType` you wrote returns a `kind` of
`.push` or `.modal`. That declaration is read for diagnostics only; whether a screen can be
taken down through UIKit directly is decided by who built the presentation, not by what it
calls itself. (`AnyPresentationType`'s closure initialisers take no `kind`: the `present:` forms build
`.custom`, and `make:push:dismiss:` builds `.push`.) A custom presentation is typed to whatever `make` returns and can only present that
type — routing another kind of view controller through it trips an assertion saying so.

Your `present` closure may take its time. A screen is not assumed to be on screen until it
actually is, so a presentation that attaches from a completion handler, after a layout pass,
or into containment of its own is not mistaken for one that failed — and once it is up it is
tracked like any other screen, whether or not anything announced its arrival.

"May take its time" has an end: **3 seconds** ([current value, may change](#current-behaviour-may-change)) after the presentation is started (the clock
starts before your closure is called, so a closure that itself takes long uses that time
up), a screen that is still not on screen is reported as failed (see *What is guaranteed*). Two things are
decided sooner. The library's own `.push`, `.modal` and `.fullScreen` are on screen when
they return or they never will be, so they fail without waiting for the 3 seconds ([current value, may change](#current-behaviour-may-change)): one run
loop turn after the `route(...)` call returns, so that whatever the caller chained onto it is
taken back with it. And a closure that returns without anything holding the view controller
it was handed (the SwiftUI screen the library built) cannot show it later, so that fails on
the next run loop turn. Keep the view controller if you mean to show it later.

## Customizing

`NavigationCoordinatable` and `TabCoordinatable` have a `customize` function applied to
the coordinator's root view:

```swift
@ViewBuilder func customize(_ view: AnyView) -> some View {
    view.tint(.orange)
}
```

It is a SwiftUI view modifier, so it customizes what SwiftUI renders. The UIKit half is
`configure`, which hands you the view controller the library built to stand for the
coordinator:

```swift
func configure(_ viewController: UIViewController) {
    viewController.tabBarItem = UITabBarItem(title: "Todos", image: UIImage(systemName: "list.bullet"), tag: 0)
    viewController.isModalInPresentation = true
}
```

That is the only way to reach the things that are not view state — `title`, `tabBarItem`,
`navigationItem`, `modalPresentationStyle` — and the only hook a `TabCoordinatable` hosted as
a real `UITabBarController` has, since there is no SwiftUI view there to modify.

| | |
|---|---|
| When | Once per view controller the library builds, before anything presents it. `viewController()` is a factory, so asking twice configures twice. |
| Where it does **not** run | The SwiftUI path (`view()`) — `customize` is the hook there — and screens whose container is built by your own presentation, which is typed to its own container. |
| Precedence | A route declaration outranks it: `.fullScreen` re-asserts its presentation style, and a tab declared with `tabBarItem:` overwrites one set here. `.modal` does not touch presentation style, so choosing `.formSheet` in `configure` works. |
| If you implement `viewController()` yourself | Yours wins, and nothing calls `configure` for you. Call it yourself. |

The two are counterparts, not equivalents. Anything `customize` does to the SwiftUI
*environment* has no UIKit expression: an `.environmentObject` injected around a `TabView`
reaches its tabs, while one injected around a `UITabBarController` would reach nothing,
because each tab is hosted separately. Inject those in the tabs themselves.

Keep navigation state subscriptions in the coordinator (or another model it owns), not in
`customize`. A modifier such as `onReceive` exists only while that SwiftUI subtree is being
rendered; a UIKit entry may be showing a native root or child coordinator with no parent
SwiftUI subtree at all:

```swift
final class AppCoordinator: NavigationCoordinatable {
    let stack = CoordinatorStack(initial: \AppCoordinator.unauthenticated)

    @Root var unauthenticated = makeUnauthenticated
    @Root var authenticated = makeAuthenticated

    private var authentication: AnyCancellable?

    init() {
        authentication = Services.shared.$authentication.sink { [weak self] state in
            switch state {
            case .authenticated:   self?.root(\.authenticated)
            case .unauthenticated: self?.root(\.unauthenticated)
            }
        }
    }

    // makeUnauthenticated() and makeAuthenticated() build the two child coordinators,
    // each defined like the coordinator in "Defining a coordinator"
}
```

Likewise, forward UIKit scene URLs to the coordinator from `scene(_:openURLContexts:)`;
`onOpenURL` remains the SwiftUI entry hook.

## Chaining

Most operations return a coordinator, so they compose:

```swift
try authenticatedCoordinator
    .focusFirst(\.todos)     // make the todos tab active
    .child                   // the NavigationViewCoordinator's child
    .popToRoot()
    .route(to: \.todo, todo.id)
```

Here `authenticatedCoordinator` is a `TabCoordinatable`: its `focusFirst(_:)` returns the
tab's own type and, like the one on a `NavigationCoordinatable`, throws
`FocusError.routeNotFound` when no tab matches — so the chain starts with `try`. On a
`NavigationCoordinatable` a route to a coordinator comes back as an `AnyCoordinator` to
`unwrap(_:)` (see [Navigating](#navigating)).

## Deep linking

```swift
@ViewBuilder func customize(_ view: AnyView) -> some View {
    view.onOpenURL { url in
        // Coordinator routes are erased to AnyCoordinator so factories can return
        // `some Coordinatable` — unwrap to get back to your own API.
        guard let coordinator = self.hasRoot(\.authenticated)?
            .unwrap(AuthenticatedCoordinator.self) else { return }

        if case .todo(let id) = try? DeepLink(url: url, todosStore: coordinator.todosStore) {
            _ = try? coordinator.focusFirst(\.todos).child.route(to: \.todo, id)
        }
    }
}
```

Routing before anything has rendered is fine — screens recorded with nowhere to go yet go
up when there is somewhere.

# Examples 📱

<img src="./Images/stinsenapp-ios.gif" alt="Stinsen Sample App">

Clone the repo and run _StinsenApp_ in `Examples/App`. Its **Testbed** tab is where the
behaviour is exercised: mixed UIKit/SwiftUI chains, back-to-back navigation, custom
presentations, embedded coordinators, UIKit tabs, and every lifecycle reason. The UI tests
in `Examples/App/UITests` drive it.

Run the suite against both entry points:

```bash
# SwiftUI entry. Put the name of a simulator you have (or `id=<udid>`) in -destination;
# `xcrun simctl list devices available` lists them.
xcodebuild test -project Examples/App/App.xcodeproj -scheme 'StinsenApp (iOS)' \
    -destination 'platform=iOS Simulator,name=iPhone 16'

# UIKit entry — same tests, booted from a SceneDelegate
TEST_RUNNER_STINSEN_UIKIT_ENTRY=1 xcodebuild test -project Examples/App/App.xcodeproj \
    -scheme 'StinsenApp (iOS)' -destination 'platform=iOS Simulator,name=iPhone 16'
```

The library's own tests run with `xcodebuild test -scheme Stinsen-Package -skipMacroValidation`
from the repository root (the package includes a macro target), and the tests hosted in the
app with
`xcodebuild test -project Examples/App/App.xcodeproj -scheme StinsenHostedTests`, each with
an iOS Simulator `-destination`.

# Differences from upstream 🔀

| | Upstream | This fork |
|---|---|---|
| Transitions | SwiftUI `NavigationLink(isActive:)`, `.sheet` | UIKit `push` / `present` |
| Platforms | iOS, tvOS, watchOS, macOS | iOS 15+ |
| Screens | SwiftUI views | SwiftUI views **or** `UIViewController`s |
| Entry | `view()` | `view()`, `viewController()`, `navigationController()` |
| Routers | `@EnvironmentObject` router, `RouterStore`, `@RouterObject` | `NavigationRouter`, `RouterStore` and `@RouterObject` removed, and no router is put in the environment — it does not cross a hosting controller boundary |
| Lifecycle | — | `CoordinatorLifecycleAware` with reasons |
| Duplicate pushes | Same route twice in a row was dropped | Not deduplicated, as in UIKit — debouncing is the app's job |

# Moving from 2.x 🧳

**Minimums go up.** iOS 14 → 15, and Swift tools 5.7 → 6.1 (Xcode 16.3 or later). See [Requirements](#requirements).

**Router injection is gone.** Replace it with closures or constructor injection — give the
view what it needs to ask, as in [Navigating](#navigating).

**Routes to coordinators are erased.** A `@Route` or `@Root` whose factory returns a
coordinator stores it as an `AnyCoordinator`, so `route(to:)`, `root(_:)`, `focusFirst(_:)`
and `hasRoot(_:)` on a `NavigationCoordinatable` hand back an `AnyCoordinator`. Call
`.unwrap(MyCoordinator.self)` to reach your coordinator's own API.

**Replaced — deprecated in 3.x, removed in 4.0.** Three 2.x APIs were renamed or replaced.
`NavigationStack` and `currentRoute` got new names for the same thing (the
[Swift API Design Guidelines](https://www.swift.org/documentation/api-design-guidelines/)
on naming say why a name should state its role); `UIKitPresentation` is replaced by a different
type, `AnyPresentationType`. The old names stay through 3.x as deprecated declarations, so existing code still compiles,
with a warning that names the replacement; they are removed in 4.0, the next major version,
as the [SemVer FAQ on deprecating functionality](https://semver.org/#how-should-i-handle-deprecating-functionality)
describes.

| 2.x | 3.0 (renamed or replaced) |
|---|---|
| `NavigationStack` | `CoordinatorStack`; the deprecated `NavigationStack` typealias shares its name with SwiftUI's `NavigationStack` |
| `stack.currentRoute` — an `Int` hash, `-1` when empty | `stack.currentRouteKey` — a `RouteKey?` |
| `UIKitPresentation(make:present:…)` | `AnyPresentationType(make:present:dismiss:)`, or `AnyPresentationType(make:push:dismiss:)` for a presentation that pushes |

**Removed in 3.0, without a deprecation period.**

| 2.x | 3.0 |
|---|---|
| `PresentationType.makePresented(...)` | No longer a requirement. A custom `PresentationType` implements `makeViewController(content:)`, `presented(parent:content:onAppeared:onDismissed:)` and `dismissed(viewController:)` — or build one with `AnyPresentationType(make:present:dismiss:)`. |
| `ViewControllerPresented` | Gone with `makePresented`, whose result carried it. Nothing replaces it; a custom presentation is the `PresentationType` above. |
| `stack.isInStack(_:)` taking a key path's hash (`Int`) | `stack.isInStack(\MyCoordinator.route)`, taking the key path itself. |
| `UIKitPresentationType` (protocol) | Conform to `PresentationType` instead; it now requires the same three methods. |
| `presented(parent:content:onAppeared:onDissmissed:)` | The label is `onDismissed:`. There is no shim for the old spelling, so a custom presentation that implements it must rename the label. |
| `TabCoordinatable.Router` (`@EnvironmentObject var router: MyTabCoordinator.Router`) | Removed: 3.0 puts no router in the environment. Pass the coordinator, or `TabRouter(coordinator:)`, into the view's initialiser. |
| `root(\.route)` for a route whose factory takes an input | Removed: it compiled in 2.1.1 and trapped when it ran. Pass the input, `root(\.route, input)`. |
| `focusFirst(_:)` on a `TabCoordinatable` or a `TabRouter` (not marked `throws`) | Now `throws` `FocusError.routeNotFound` when the route is not one of the tabs, where 2.1.1 trapped. Calls need `try` (or `try?`); the compiler points at each one. |

The two tables above are the ones most apps meet. The complete list follows, one line per symbol.

<details>
<summary>Every public symbol removed since 2.1.1</summary>

Taken from a comparison of the public symbols of 2.1.1 and 3.0: every symbol that is no longer declared as it was. Where the old name is still there as a deprecated declaration, it says so. Counts are overloads.


**Router injection: `NavigationRouter`**

* `NavigationRouter<T>` (the class), `init(id:coordinator:)`, `.id`, `.coordinator`, `.objectWillChange` — removed. No replacement: no router is put in the environment. Give the view closures or constructor-injected values.
* `NavigationRouter.route(to:)` ×2, `route(to:_:)` ×2 — removed from the router; same call on the coordinator. Call `route(to:)` / `route(to:_:)` on the coordinator itself.
* `NavigationRouter.root(_:)` ×4, `root(_:_:)` ×2 — removed from the router; same call on the coordinator. Call `root(_:)` / `root(_:_:)` on the coordinator itself.
* `NavigationRouter.root(_:_:comparator:)` ×2 — removed. No replacement: `root` takes no `comparator:` any more.
* `NavigationRouter.focusFirst(_:)` ×4, `focusFirst(_:_:)` ×2, `focusFirst(_:_:comparator:)` ×2 — removed from the router; same call on the coordinator. Call `focusFirst(...)` on the coordinator itself, `comparator:` forms included.
* `NavigationRouter.isRoot(_:)` ×3, `isRootk(_:)` ×1 (a typo in 2.1.1) — removed; the coordinator no longer has `isRoot` either. Use `hasRoot(_:)` on the coordinator: `!= nil` for a coordinator route, a `Bool` for a view or view-controller route.
* `NavigationRouter.isRoot(_:_:)` ×2, `isRoot(_:_:comparator:)` ×2 — removed. No replacement: the root's input is no longer compared. Compare it in the app.
* `NavigationRouter.hasRoot(_:)` ×2 — removed from the router; same call on the coordinator. Call `hasRoot(_:)` on the coordinator.
* `NavigationRouter.hasRoot(_:_:)` ×1, `hasRoot(_:_:comparator:)` ×1 — removed. No replacement: the input is no longer compared.
* `NavigationRouter.dismissCoordinator(_:)`, `popLast(_:)`, `popToRoot(_:)` — removed from the router; same call on the coordinator. Call them on the coordinator itself.
* `NavigationRouter.pop(_:)` — removed. No direct replacement. `popLast(_:)` closes the top screen; `popTo(id:_:)` closes down to a named one.

**Router lookup: `RouterStore`, `@RouterObject`**

* `RouterStore` (class), `store(router:)`, `shared`, `retrieve()` — removed. No replacement: the router is gone, and so is its registry.
* `@RouterObject` (property wrapper), `wrappedValue`, `init()` — removed. No replacement: it read the router out of `RouterStore`.
* `routerStorable` ×2 and `RouterStoreType` on `NavigationCoordinatable`; same ×3 on `TabCoordinatable` — removed. No replacement: they served `RouterStore`, and the core never calls them. An implementation you wrote is just an unused property now.

**Helpers**

* `WeakMapTable.value(forKey:default:)`, `forceCastedValue(forKey:default:)` — removed. No replacement: helpers only `RouterStore` used. `WeakMapTable` itself, `value(forKey:)` and `setValue(_:forKey:)` remain.
* `StringIdentifiable` (protocol), `StringIdentifiable.id` — removed. Use `Identifiable`; `Coordinatable` already refines it and `id: String` is unchanged.

**Route declarations and the stack**

* `NavigationRoute.init(wrappedValue:_:)` with an `AnyPresentationType` or `any PresentationType`, ×4 — signature replaced; call sites unchanged. Same call, now generic over `ViewOutput` / `CoordOutput`. `@Route(.push) var x = makeX` is unchanged.
* `NavigationStack<T>` (class) — renamed → `CoordinatorStack`; the old name stays as a deprecated typealias through 3.x. Use `CoordinatorStack`; `NavigationStack` stays as a deprecated typealias.
* `NavigationStack.isInStack(_ keyPathHash: Int)` — removed (the `Int` form). Use `stack.isInStack(\MyCoordinator.route)`.
* `NavigationStack.currentRoute` (`Int`) — kept, deprecated (renamed). Use `currentRouteKey`; `currentRoute` stays as deprecated.
* `NavigationStack.init(initial:_:)` (a `PartialKeyPath` and an `Any?` input) — renamed with the type, and replaced by two initialisers on `CoordinatorStack`: `init(initial:)` for a `@Root` that takes no input, and `init(initial:_:)` for one that takes an input of the type it declares. `CoordinatorStack(initial: \MyCoordinator.start)` and `CoordinatorStack(initial: \MyCoordinator.start, input)` compile as before. A key path that is not a `@Root`, a missing input or an input of another type is a compile error where 2.1.1 trapped when the coordinator was set up; a key path held in a `PartialKeyPath` variable, or an input typed `Any?`, has to be given its real type.
* `NavigationCoordinatable.stack` (typed `NavigationStack<Self>`) — type changed; source-compatible. `stack` is now a `CoordinatorStack<Self>`.
* `NavigationCoordinatable.Router` (typealias of `NavigationRouter<Self>`) — removed. No replacement: it went with `NavigationRouter`.
* `TabCoordinatable.Router` (typealias of `TabRouter<Self>`) — removed. 3.0 does not inject it into the environment; pass the coordinator, or `TabRouter(coordinator:)`, in. `TabRouter` stays.

**Root queries on the coordinator**

* `NavigationCoordinatable.root(_:_:comparator:)` ×4 (protocol requirement + extension, Coordinatable and View outputs) — removed. No replacement: `root` takes no `comparator:`, and always builds the new root.
* `NavigationCoordinatable.root(_:)` for a route that takes an input ×4 (requirement + extension, Coordinatable and View outputs) — removed. It compiled in 2.1.1 and trapped when called. Pass the input: `root(_:_:)`.
* `NavigationCoordinatable.root(_:_:)` with `Input: Equatable` ×4 — signature replaced; call sites unchanged. Same call; the `Equatable` constraint is gone, and so is skipping an equal input.
* `NavigationCoordinatable.isRoot(_:)` ×8 (no input; requirement + extension, Coordinatable/View, `Void` and generic forms) — removed. Use `hasRoot(_:)`: `!= nil` for a coordinator route, a `Bool` otherwise.
* `NavigationCoordinatable.isRoot(_:_:)` ×4, `isRoot(_:_:comparator:)` ×4 — removed. No replacement: the input is no longer compared.
* `NavigationCoordinatable.hasRoot(_:_:)` ×2, `hasRoot(_:_:comparator:)` ×2 — removed. No replacement: the input is no longer compared.
* `NavigationCoordinatable.hasRoot(_:)` ×3 (the protocol requirement, and the `Void` forms) — moved to the extension; `Void` forms folded into the generic one. Same call. `@discardableResult` is gone.

**Presentation**

* `PresentationType.makePresented(presentable:nextId:coordinator:)`, same on `UIKitPresentation` and `AnyPresentationType` — removed. Implement `makeViewController(content:)`, `presented(parent:content:onAppeared:onDismissed:)` and `dismissed(viewController:)`, or build one with `AnyPresentationType(make:present:dismiss:)`.
* `Presented` (enum), `Presented.viewController(_:)`, `Presented.type`, `ViewControllerPresented` — removed. No replacement: they were the result of `makePresented`.
* `UIKitPresentationType` (protocol) and its `makeViewController(content:)`, `dismissed(viewController:)`, `presented(parent:content:onAppeared:onDissmissed:)` — removed; its requirements moved up into `PresentationType`. Conform to `PresentationType`, which now requires those three methods itself. The label `onDissmissed:` became `onDismissed:`.
* `UIKitPresentation.init(make:present:dismiss:)`, `init(make:present:)` — kept as deprecated (gained `kind:`, default `.custom`). Still compiles with a deprecation warning. Use `AnyPresentationType(make:present:dismiss:)`.
* `UIKitPresentation.presented(parent:content:onAppeared:onDissmissed:)` — renamed (argument label `onDissmissed:` → `onDismissed:`). The label is now `onDismissed:`; there is no shim for the old spelling.

Also changed, and visible to your code:

* A `present:` presentation without `dismiss:`, closed one screen deep (its navigation controller holds the root and this screen), now pops that screen. In 2.x it did nothing when the navigation controller was the app's root, and closed the whole modal when the navigation controller was itself presented modally. If you need the 2.x behaviour, pass `dismiss:`.
* `root(_:)` and `root(_:_:)` always build the new root now. In 2.1.1 a call for the route that was already the root (with an equal input, if it took one) returned the current root and changed nothing. Check with `hasRoot(_:)` first if your code relies on that; it compares only the route, not the input, so if the input matters, compare it in your app.
* `focusFirst(_:)` on a `TabCoordinatable` ×2 and on a `TabRouter` ×2 now `throws` `FocusError.routeNotFound` when the route is not one of the tabs, where 2.1.1 stopped with a bare `fatalError()`. Add `try`. `FocusError.errorDescription` is a `String?` now, so `localizedDescription` says "Route not found".
* `hasRoot(_:)` on a coordinator route is no longer `@discardableResult`: an unused result is a warning.
* Public declarations are `@MainActor` (or `nonisolated`, for `AnyCoordinator`, `Coordinatable.id` and a few like them). `Coordinatable` and its refinements are `@preconcurrency @MainActor`. In the Swift 6 language mode, call Stinsen from the main actor: from a synchronous nonisolated function a call can be an error (for example `route(to:_:)` and `popLast()` on a generic coordinator, whose values cannot cross to the main actor), and forming a route key path there (`\.someRoute`) is always an error, as the compiler reported in Xcode 26.6 (not checked by a test in this repository). Some other calls there are reported only as warnings.

</details>

# Not supported 🚫

* **SwiftUI environment across screens.** Each screen is its own hosting controller. Build
  the `UIHostingController` yourself and inject there, or pass values in.
* **Sharing one `UINavigationController` between sibling coordinators.** Parent → child
  sharing is supported and intended; siblings are ambiguous about which stack a push means.
* **Built-in state restoration.** Nothing is saved or restored for you. Saving and replaying
  a coordinator's line of screens is opt-in: conform to `RouteLineProviding`, then use
  `captureRouteLineSnapshot()` and `restoreRouteLineSnapshot(from:)` (the `@RouteLineEntry`
  macro is in the separate `StinsenRouteLine` product).
* **SwiftUI's `NavigationStack(path:)` interop.** Do not mix.
* **New enum cases.** Public enums such as `PresentationKind`, `ScreenDisappearReason`,
  `ScreenPresentationFailure` and `FocusError` may gain cases in a minor version. Give a
  `switch` over them a plain `default:` case. `@unknown default` is meant for enums of binary frameworks built
  for library evolution, and Stinsen is a source package.
* **Non-iOS platforms.** `Package.swift` also declares macOS, only so the route-line macro's
  tests can build on the build machine; the library is for iOS only.

# Installation 💾

## Requirements

* **Swift 6.1 or later** to compile (Xcode 16.3 or later): `Package.swift` declares
  `swift-tools-version: 6.1`.
* **iOS 15** or later.
* The package builds in the **Swift 5 language mode** (`swiftLanguageModes: [.v5]`),
  whatever mode your app uses. Apps in the Swift 6 language mode can use it too:
  coordinators declared as in this README compile, with or without `@MainActor` on the
  class. If the class declares its conformance in an extension
  (`extension X: NavigationCoordinatable`), mark the class itself `@MainActor`: without it the
  compiler (Xcode 26.6) rejects `let stack = CoordinatorStack(...)` as a main actor-isolated
  default value in a nonisolated context. Call Stinsen from the main actor: from a synchronous nonisolated function a call
  can be an error, and a route key path (`\.someRoute`) formed there always is.
  The consumer target `Tests/StinsenSwift6ConsumerTests` (Swift 6 language mode) compiles,
  with Swift 6.3.3, coordinators with and without `@MainActor` and calls made from the main
  actor. That calls from a nonisolated function can be errors is what the compiler reported
  in Xcode 26.6; no test in this repository checks it.
* The 6.1 minimum is set by the language features the sources use. It has not been
  confirmed by building with a Swift 6.1 toolchain, and no CI checks it; the code was built
  and tested with Swift 6.3.3.

## SPM

`File / Add Package Dependencies…`, then this repository's URL, or in `Package.swift`:

```swift
.package(url: "https://github.com/PRNDcompany/stinsen.git", from: "3.0.0")
```

`from: "3.0.0"` resolves once the `3.0.0` tag exists. Until then, pin the commit that has the 3.0 sources: `.package(url: "https://github.com/PRNDcompany/stinsen.git", revision: "<commit sha>")`.

The package depends on `swift-syntax` for the `StinsenRouteLine` macro product.

## CocoaPods

There is no podspec for 3.0 yet: `Stinsen.podspec` in this repository still describes
version 2.0.11 from upstream's source. Use Swift Package Manager for 3.0.

# Who are responsible? 🙋🏿‍♂️

Upstream _Stinsen_ was created at Byva and is maintained by
[@rundfunk47](https://github.com/rundfunk47/). This fork is maintained separately.

# Why the name "Stinsen"? 🚂

_Stins_ is short in Swedish for "Station Master", and _Stinsen_ is the definite article,
"The Station Master". Colloquially the term mostly referred to the Train Dispatcher, who
is responsible for routing the trains. The logo is based on a wooden statue of a _stins_
near the train station in Linköping, Sweden.

# License 📃

_Stinsen_ is released under an MIT license. See [LICENSE](./LICENSE) for more information.
