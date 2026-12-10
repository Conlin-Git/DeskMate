import AppKit
import SceneKit

final class PetView: SCNView {
    let player: Player
    private(set) var imported:ImportedModel?
    private var blink = Blink()
    private var flickEffect: FlickEffect?
    var mouthOpening = 0.0
    var conversationMood: FaceMood?
    var preview=false
    var slots:[PetAction]=[]
    var onCamera:((Float)->Void)?
    static let desktopProjectionHeight=1.59
    var standingHeight:Double {imported == nil ? 1.17435:1.25}
    var animated:Bool {imported?.canAnimate ?? true}
    func show(_ model:ImportedModel?, profile:Profile) {
        let now=ProcessInfo.processInfo.systemUptime
        flickEffect?.hide()
        player.keepsHandsClear=model == nil
        player.resetToIdle(at:now)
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
        player.tick(time)
        if !preview {followMouse(time:time)}
        if imported == nil {
            var mood = conversationMood ?? FaceMood(action:player.action)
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
    var onTap: (() -> Void)?
    var onAction: ((PetAction) -> Void)?
    var onMoved: (() -> Void)?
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
        allowsCameraControl=false; preferredFramesPerSecond=30; antialiasingMode = .multisampling2X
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
    override func accessibilityPerformPress()->Bool { tap();return true }
    private func tap() {
        if let onTap { onTap() } else { randomAction() }
    }
    func randomAction(){ if animated,let a=slots.randomElement(){onAction?(a)} }
    func beginDrag(at point: NSPoint, time: TimeInterval, secondary: Bool) {
        self.secondary=secondary; dragging=false; movedWindow=false
        pressTime=time
        firstPoint=point
        windowOriginAtPress=window?.frame.origin ?? .zero
    }
    func drag(to point:NSPoint) {
        let dx=point.x-firstPoint.x, dy=point.y-firstPoint.y
        guard dragging || hypot(dx,dy)>3 else {return}
        dragging=true
        if !secondary, !preview, let window {
            movedWindow=true
            window.setFrameOrigin(NSPoint(x:windowOriginAtPress.x+dx,y:windowOriginAtPress.y+dy))
        }
    }
    private func endDrag(_ event:NSEvent) {
        if movedWindow { movedWindow=false;onMoved?() }
        else if !dragging {
            if secondary {
                if event.timestamp-pressTime < moveHoldDuration { onMenu?(event) }
            } else { tap() }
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
}
