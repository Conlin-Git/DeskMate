import AppKit
import SceneKit

final class PetView: SCNView {
    let player: Player
    private(set) var imported:ImportedModel?
    private var blink = Blink()
    private var flickEffect: FlickEffect?
    var mouthOpening = 0.0
    var conversationMood: FaceMood?
    /// The cursor has rested on the character for a moment.
    var hovering = false
    /// Body turn around the vertical axis, eased toward this target every frame.
    var heading: Float = 0
    private var shownHeading: Float = 0
    private var lastHeadingTime = ProcessInfo.processInfo.systemUptime
    private var hitCache: (time: Double, rects: [CGRect])?
    var preview=false
    var slots:[PetAction]=[]
    var onCamera:((Float)->Void)?
    static let desktopProjectionHeight=1.59
    /// Motion clips are baked at 30 fps and sampled on Hermite curves, so every display refresh shows a new pose.
    static let motionRate=120
    var standingHeight:Double {imported == nil ? 1.17435:1.25}
    var animated:Bool {imported?.canAnimate ?? true}
    func show(_ model:ImportedModel?, profile:Profile) {
        let now=ProcessInfo.processInfo.systemUptime
        flickEffect?.hide()
        player.keepsHandsClear=model == nil
        player.resetToIdle(at:now)
        heading=0;shownHeading=0;hovering=false
        player.character.root.simdOrientation=simd_quatf(angle:0,axis:SIMD3(0,1,0))
        player.character.chairHidden=false
        gaze = .zero
        lastGazeTime=now
        player.character.look(.zero)
        imported?.root.removeFromParentNode()
        imported=model
        player.character.root.isHidden=model != nil
        if let model {
            scene?.rootNode.addChildNode(model.root)
            model.bind(to:player.character,overrides:profile.mapping)
            model.apply(source:player.character)
        }
        slots=profile.slots.compactMap{PetAction(rawValue:$0)}
        yaw=profile.yaw;updateCamera()
        setAccessibilityLabel(profile.name+"，点击播放动作")
    }
    func tick(_ time:Double) {
        guard animated else{return}
        let step = Float(min(0.1,max(0,time-lastHeadingTime)))
        lastHeadingTime = time
        if shownHeading != heading {
            let gap = atan2(sin(heading-shownHeading),cos(heading-shownHeading))
            shownHeading = abs(gap) < 0.002 ? heading : shownHeading+gap*(1-exp(-9*step))
            player.character.root.simdOrientation = simd_quatf(angle:shownHeading,axis:SIMD3(0,1,0))
        }
        player.tick(time)
        hitCache = nil
        if !preview {followMouse(time:time)}
        if imported == nil {
            var mood = conversationMood ?? (hovering && player.action == nil ? .smile : FaceMood(action:player.action))
            if player.action == .coinFlick, let clipTime = player.clipTime,
               let release = player.character.clips[.coinFlick]?.releaseFrame,
               abs(clipTime-Double(release)/30+0.09) < 0.27 {
                mood = .angry
            }
            player.character.face?.apply(mood,
                                         blink:blink.amount(at:time), opening:mouthOpening)
        }
        if imported == nil, player.action == .coinFlick, let time = player.clipTime {
            if flickEffect == nil { flickEffect=FlickEffect(character:player.character) }
            flickEffect?.update(clipTime:time,camera:cameraNode)
        } else { flickEffect?.hide() }
        imported?.apply(source:player.character)
        needsDisplay=true
    }
    var headPoint:NSPoint {
        let character = player.character
        let eyeLine = imported?.head.simdWorldPosition ?? character.head.simdConvertPosition(character.gazeOrigin,to:nil)
        let position = projectPoint(SCNVector3(eyeLine))
        return NSPoint(x:CGFloat(position.x),y:isFlipped ? bounds.height-CGFloat(position.y) : CGFloat(position.y))
    }
    override func scrollWheel(with event:NSEvent) {
        rotateByScroll(horizontal:event.scrollingDeltaX,vertical:event.scrollingDeltaY,
                       precise:event.hasPreciseScrollingDeltas)
    }
    func rotateByScroll(horizontal: CGFloat, vertical: CGFloat, precise: Bool) {
        let delta = abs(horizontal) >= abs(vertical) ? horizontal : vertical
        guard delta != 0 else { return }
        orbit(dx:precise ? delta : delta*8)
        onCamera?(yaw)
    }
    let cameraNode=SCNNode()
    private(set) var yaw: Float = 0
    private var gazeAtActionStart = SIMD2<Float>.zero
    private var gazeReturnTime = 0.0
    private var gaze = SIMD2<Float>.zero
    private var lastGazeTime = ProcessInfo.processInfo.systemUptime
    var onMenu: ((NSEvent) -> Void)?
    var onTap: ((BodyPart) -> Void)?
    var onAction: ((PetAction) -> Void)?
    /// The window started to move with the pointer.
    var onLift: (() -> Void)?
    /// The window was released after a move; true when it was shaken hard.
    var onMoved: ((Bool) -> Void)?
    var onDropText: ((String) -> Void)?
    private var shake = ShakeMeter()
    private(set) var isTracking = false
    private var firstPoint=NSPoint.zero
    private var windowOriginAtPress=NSPoint.zero
    private let moveHoldDuration: TimeInterval = 0.35
    private var pressTime: TimeInterval = 0
    private(set) var movedWindow = false
    private var dragging=false, secondary=false
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    init(character:Character) {
        player=Player(character)
        super.init(frame:.zero,options:nil)
        let world=SCNScene();scene=world
        backgroundColor = .clear
        world.background.contents=NSColor.clear
        wantsLayer=true;layer?.isOpaque=false
        allowsCameraControl=false; preferredFramesPerSecond=PetView.motionRate; antialiasingMode = .multisampling2X
        world.rootNode.addChildNode(character.root)
        cameraNode.camera=SCNCamera();cameraNode.camera?.usesOrthographicProjection=true
        cameraNode.camera?.zNear=0.01;cameraNode.camera?.zFar=20
        world.rootNode.addChildNode(cameraNode);pointOfView=cameraNode
        func light(_ type:SCNLight.LightType,_ intensity:CGFloat,_ position:SCNVector3) {
            let node=SCNNode();let source=SCNLight();source.type=type;source.intensity=intensity
            node.light=source;node.position=position
            if type != .ambient {node.look(at:SCNVector3(0,0.55,0))}
            world.rootNode.addChildNode(node)
        }
        light(.ambient,650,SCNVector3Zero)
        light(.directional,670,SCNVector3(-1.5,2.5,2.5))
        light(.directional,280,SCNVector3(1.5,1,-1.5))
        resetView()
        registerForDraggedTypes([.string])
        setAccessibilityElement(true);setAccessibilityRole(.button)
        setAccessibilityLabel("御坂美琴，点击随机播放动作")
    }
    required init?(coder:NSCoder) { fatalError() }
    func resetView(){ yaw=0;updateCamera();onCamera?(yaw) }
    func orbit(dx:CGFloat) {
        yaw=(yaw-Float(dx)*0.013).truncatingRemainder(dividingBy:2 * .pi)
        updateCamera()
    }
    func updateCamera() {
        let halfHeight=Self.desktopProjectionHeight/2
        let target=SIMD3<Float>(0,Float(min(0.66,halfHeight-0.035)),0)
        cameraNode.simdPosition=target+SIMD3(sin(yaw),0,cos(yaw))*3
        cameraNode.simdOrientation=simd_quatf(angle:yaw,axis:SIMD3(0,1,0))
        cameraNode.camera?.orthographicScale=halfHeight
        needsDisplay=true
    }
    override func accessibilityPerformPress()->Bool { tap(.body);return true }
    private func tap(_ part:BodyPart) {
        if let onTap { onTap(part) } else { randomAction() }
    }
    func randomAction(){ if animated,let a=slots.randomElement(){onAction?(a)} }
    func beginDrag(at point: NSPoint, time: TimeInterval, secondary: Bool) {
        self.secondary=secondary; dragging=false; movedWindow=false
        isTracking=true
        shake.reset()
        pressTime=time
        firstPoint=point
        windowOriginAtPress=window?.frame.origin ?? .zero
    }
    func drag(to point:NSPoint) {
        let dx=point.x-firstPoint.x, dy=point.y-firstPoint.y
        guard dragging || hypot(dx,dy)>3 else {return}
        dragging=true
        if !secondary, !preview, let window {
            if !movedWindow { movedWindow=true; onLift?() }
            shake.add(point,at:ProcessInfo.processInfo.systemUptime)
            window.setFrameOrigin(NSPoint(x:windowOriginAtPress.x+dx,y:windowOriginAtPress.y+dy))
        }
    }
    private func endDrag(_ event:NSEvent) {
        isTracking=false
        if movedWindow { movedWindow=false;onMoved?(shake.dizzy) }
        else if !dragging {
            if secondary {
                if event.timestamp-pressTime < moveHoldDuration { onMenu?(event) }
            } else { tap(bodyPart(atScreen:firstPoint)) }
        }
        dragging=false
    }
    override func mouseDown(with event:NSEvent) {
        beginDrag(at:NSEvent.mouseLocation,time:event.timestamp,secondary:event.modifierFlags.contains(.control))
    }
    override func mouseDragged(with event:NSEvent) {drag(to:NSEvent.mouseLocation)}
    override func mouseUp(with event:NSEvent) {endDrag(event)}
    override func rightMouseDown(with event:NSEvent) {beginDrag(at:NSEvent.mouseLocation,time:event.timestamp,secondary:true)}
    override func rightMouseDragged(with event:NSEvent) {drag(to:NSEvent.mouseLocation)}
    override func rightMouseUp(with event:NSEvent) {endDrag(event)}
    func play(_ action:PetAction,at time:Double,repeating:Bool=false) {
        gazeAtActionStart=gaze
        gazeReturnTime=time
        player.play(action,at:time,repeating:repeating)
    }
    func startDancing(at time:Double) {
        gazeAtActionStart=gaze
        gazeReturnTime=time
        player.startDancing(at:time)
    }
    func followMouse(at screenPoint: NSPoint = NSEvent.mouseLocation, time: Double = ProcessInfo.processInfo.systemUptime) {
        let character = player.character
        if player.action != nil {
            let t=Float(min(1,max(0,(time-gazeReturnTime)/0.22)))
            gaze=gazeAtActionStart*(1-t*t*(3-2*t))
            lastGazeTime=time
            character.look(gaze)
            return
        }
        guard let window else { return }
        let eye = cameraNode.simdConvertPosition(character.gazeOrigin, from: character.head)
        let pointsPerUnit = Float(bounds.height) / (2 * Float(cameraNode.camera!.orthographicScale))
        let cursor = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        let dx = Float(cursor.x - bounds.midX) - eye.x * pointsPerUnit
        let dy = Float(cursor.y - bounds.midY) * (isFlipped ? -1 : 1) - eye.y * pointsPerUnit
        let factor = Float(1 - exp(-10 * min(0.15, max(0,time - lastGazeTime))))
        lastGazeTime = time
        // A screen-space target, expressed in the character's axes as the camera orbits.
        let horizontal = atan2(sin(yaw) + cos(yaw) * dx / 65,
                               cos(yaw) - sin(yaw) * dx / 65)
        let target = SIMD2<Float>(min(1,max(-1,horizontal / 1.15)), tanh(dy / 85))
        gaze += (target - gaze) * factor
        character.look(gaze)
    }

    // MARK: Pointer geometry

    private func viewPoint(_ screen: NSPoint) -> NSPoint? {
        guard let window else { return nil }
        return convert(window.convertPoint(fromScreen:screen),from:nil)
    }
    /// A projected world point in view coordinates with y pointing up.
    private func project(_ p: SIMD3<Float>) -> CGPoint {
        let v = projectPoint(SCNVector3(p))
        return CGPoint(x:CGFloat(v.x),y:isFlipped ? bounds.height-CGFloat(v.y) : CGFloat(v.y))
    }
    private func joint(_ name: String) -> SCNNode? {
        player.character.bones.first { $0.name == "mixamorig:"+name }
    }
    /// True when the point is over the figure rather than the transparent margin.
    func hitsCharacter(screenPoint: NSPoint) -> Bool {
        guard let point = viewPoint(screenPoint), bounds.contains(point) else { return false }
        guard imported == nil else { return true }
        let time = ProcessInfo.processInfo.systemUptime
        if hitCache == nil {
            let character = player.character
            let rects = character.silhouette.projected(joints:character.bones+[character.eyes],camera:cameraNode,
                                                       bounds:bounds,flipped:isFlipped)
            hitCache = (time,rects.map { $0.insetBy(dx:-4,dy:-4) })
        }
        return hitCache?.rects.contains { $0.contains(point) } ?? true
    }
    func bodyPart(atScreen screen: NSPoint) -> BodyPart {
        guard imported == nil, let point = viewPoint(screen), let head = joint("Head"), let neck = joint("Neck") else { return .body }
        let p = isFlipped ? CGPoint(x:point.x,y:bounds.height-point.y) : point
        let hands = ["LeftHandMiddle1","RightHandMiddle1"].compactMap(joint).map { project($0.simdWorldPosition) }
        let knees = ["LeftLeg","RightLeg"].compactMap(joint).map { project($0.simdWorldPosition) }
        return BodyPart.classify(p,head:project(head.simdWorldPosition),neck:project(neck.simdWorldPosition),
                                 hands:hands,knees:knees,height:bounds.height)
    }
    /// View points per world unit.
    var pointsPerUnit: CGFloat { bounds.height/(2*CGFloat(cameraNode.camera?.orthographicScale ?? 1)) }
    /// Height above the window's bottom edge of a world-space level, such as the floor or a seat.
    func height(ofLevel y: Float) -> CGFloat { project(SIMD3(0,y,0)).y }

    // MARK: Dropped text

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDropText != nil && sender.draggingPasteboard.canReadObject(forClasses:[NSString.self],options:nil) ? .copy : []
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let text = sender.draggingPasteboard.readObjects(forClasses:[NSString.self],options:nil)?.first as? String,
              !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return false }
        onDropText?(text)
        return true
    }
}
