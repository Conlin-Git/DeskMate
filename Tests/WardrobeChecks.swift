import AppKit
import SceneKit

/// Imports abstract test items (flat colour patches and a sphere), wears them and takes them off again.
func checkWardrobe(_ view: PetView, library: Library, scratch: URL) throws {
    let files = FileManager.default
    let source = scratch.appendingPathComponent("wardrobe-source")
    try? files.removeItem(at:source)
    try files.createDirectory(at:source,withIntermediateDirectories:true)
    func png(_ name: String, opaque: Bool, draw: (CGContext) -> Void) throws -> URL {
        let ctx = CGContext(data:nil,width:256,height:256,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                            bitmapInfo:(opaque ? CGImageAlphaInfo.noneSkipLast : CGImageAlphaInfo.premultipliedLast).rawValue)!
        draw(ctx)
        let url = source.appendingPathComponent(name)
        try OutfitPainter.writePNG(ctx.makeImage()!,to:url)
        return url
    }
    func cgImage(_ value: Any?) -> CGImage? {
        guard let value, CFGetTypeID(value as CFTypeRef) == CGImage.typeID else { return nil }
        return (value as! CGImage)
    }
    func rgba(_ image: CGImage) -> [UInt8] {
        var out = [UInt8](repeating:0,count:image.width*image.height*4)
        out.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data:raw.baseAddress,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:image.width*4,
                                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
        }
        return out
    }
    // Opaque mask: the lower half of the UV square (brightness is the region).
    let mask = try png("mask.png",opaque:true) { ctx in
        ctx.setFillColor(CGColor(gray:0,alpha:1)); ctx.fill(CGRect(x:0,y:0,width:256,height:256))
        ctx.setFillColor(CGColor(gray:1,alpha:1)); ctx.fill(CGRect(x:0,y:0,width:256,height:128))
    }
    // Transparent overlay: one flat red square in the upper half.
    let overlay = try png("overlay.png",opaque:false) { ctx in
        ctx.setFillColor(CGColor(srgbRed:1,green:0,blue:0,alpha:1)); ctx.fill(CGRect(x:32,y:160,width:64,height:64))
    }
    let sphere = source.appendingPathComponent("sphere.scn")
    let scene = SCNScene(); scene.rootNode.addChildNode(SCNNode(geometry:SCNSphere(radius:0.03)))
    try check(scene.write(to:sphere,options:nil,delegate:nil,progressHandler:nil),"写出测试饰品")

    let profile = "original"
    try? files.removeItem(at:library.wardrobeFolder(profile))
    var top = try library.importWardrobe(mask,as:.mask(.top),profile:profile)
    try check(top.spec.fabric == .cotton && top.spec.mask == "mask.png","区域遮罩默认带棉布纹理")
    top.spec.tint = "#3366CC"; top.spec.fabric = .denim
    try library.save(top)
    let shoes = try library.importWardrobe(overlay,as:.overlay(.shoes),profile:profile)
    let charm = try library.importWardrobe(sphere,as:.model,profile:profile)
    try check(charm.isAccessory && charm.spec.bone == "Head","饰品默认挂在头部")
    let empty = source.appendingPathComponent("empty"); try files.createDirectory(at:empty,withIntermediateDirectories:true)
    try check((try? library.importWardrobe(empty,as:.folder,profile:profile)) == nil,"缺少 item.json 的文件夹不能导入")
    var escape = WardrobeItem.Spec(name:"越界",slot:.top); escape.overlay = "../mask.png"
    let escapeFolder = source.appendingPathComponent("escape"); try files.createDirectory(at:escapeFolder,withIntermediateDirectories:true)
    try JSONEncoder().encode(escape).write(to:escapeFolder.appendingPathComponent("item.json"))
    try check((try? library.importWardrobe(escapeFolder,as:.folder,profile:profile)) == nil,"服饰文件名不能指向文件夹外")
    let items = library.wardrobe(profile)
    try check(items.map(\.id) == [top.id,shoes.id,charm.id],"服饰按导入顺序列出")
    try check(items[0].spec.tint == "#3366CC" && items[0].spec.fabric == .denim,"服饰调整写回 item.json")

    var outfit = Outfit()
    outfit.worn[WardrobeSlot.top.rawValue] = top.id
    outfit.worn[WardrobeSlot.shoes.rawValue] = shoes.id
    outfit.accessories = [charm.id]
    var dressedProfile = Profile.original; dressedProfile.outfit = outfit
    let decoded = try JSONDecoder().decode(Profile.self,from:JSONEncoder().encode(dressedProfile))
    try check(decoded.outfit == outfit,"搭配随角色设置保存")
    let legacy = try JSONEncoder().encode(Profile.original)
    try check((try JSONDecoder().decode(Profile.self,from:legacy)).outfit == nil,"旧设置没有搭配也能读取")

    view.show(nil,profile:.original)
    let character = view.player.character
    let other = PetView(character:Character(sharing:character))
    other.show(nil,profile:.original)
    func body(_ v: PetView) -> SCNMaterial? {
        v.player.character.root.childNode(withName:"character",recursively:false)?.geometry?.materials.first
    }
    let original = body(view)?.diffuse.contents
    try check(original is NSImage,"默认服装使用原贴图")
    try check(Set(["Head","LeftHand","RightFoot"]).isSubset(of:view.accessoryBones),"内置角色可挂头、手、脚")

    view.dress(outfit,items:items)
    let head = character.bones.first { $0.name == "mixamorig:Head" }!
    let holders = head.childNodes.filter { $0.name == "accessory" }
    try check(holders.count == 1,"饰品挂到头部骨骼")
    let m = holders[0].simdWorldTransform
    try check(abs(simd_length(SIMD3(m.columns.0.x,m.columns.0.y,m.columns.0.z))-1) < 0.01,"饰品大小按角色米制换算")
    let deadline = Date().addingTimeInterval(30)
    while cgImage(body(view)?.normal.contents) == nil && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.05)) }
    guard let material = body(view), let diffuse = cgImage(material.diffuse.contents),
          let normal = cgImage(material.normal.contents), let shine = cgImage(material.specular.contents) else {
        throw PetError("验证失败 · 后台绘制完成后换上服装贴图")
    }
    let W = OutfitPainter.image(character.textureURL!)!.width
    func px(_ n: Int) -> Int { n*W/4096 }
    try check(diffuse.width == W && normal.width == OutfitPainter.detailWidth && shine.width == normal.width,"颜色贴图保持原分辨率，细节贴图限宽")
    try check(body(other)?.diffuse.contents is NSImage,"预览换装不影响另一个视图")
    let base = rgba(OutfitPainter.image(character.textureURL!)!), painted = rgba(diffuse)
    // The red square sits at rows 32...96 from the top; the mask covers the lower half.
    let square = (64*W/256*W+64*W/256)*4
    try check(painted[square] > 240 && painted[square+1] < 15 && painted[square+2] < 15,"贴图层画到 UV 对应位置")
    var recoloured = 0, outside = 0
    for row in stride(from:px(2100),to:W,by:97) { for col in stride(from:0,to:W,by:89) {
        let i = (row*W+col)*4
        let r = Int(base[i]), g = Int(base[i+1]), b = Int(base[i+2])
        guard max(r,g,b)-min(r,g,b) > 40 || r+g+b > 300 else { continue }
        if painted[i+2] > painted[i] { recoloured += 1 }
    } }
    for row in stride(from:px(200),to:px(1900),by:97) { for col in stride(from:px(300),to:W,by:89) {
        // Skip the overlay square at rows and columns 512...1536.
        if (px(480)...px(1570)).contains(row) && (px(480)...px(1570)).contains(col) { continue }
        let i = (row*W+col)*4
        if painted[i] != base[i] || painted[i+2] != base[i+2] { outside += 1 }
    } }
    try check(recoloured > 20,"遮罩区域改成蓝色")
    try check(outside == 0,"遮罩外的贴图不变")
    // Raw bytes: the normal map is linear data and must not go through a colour conversion.
    try check(normal.colorSpace?.name == CGColorSpace.linearSRGB && normal.bytesPerRow == normal.width*4,"法线贴图按线性数据保存")
    let n = [UInt8](normal.dataProvider!.data! as Data)
    func tilted(_ rows: StrideTo<Int>) -> Int {
        var count = 0
        for row in rows { for col in stride(from:0,to:normal.width,by:37) {
            let i = (row*normal.width+col)*4
            if abs(Int(n[i])-128) > 6 || abs(Int(n[i+1])-128) > 6 { count += 1 }
        } }
        return count
    }
    try check(tilted(stride(from:1100,to:2048,by:41)) > 100 && tilted(stride(from:0,to:1000,by:41)) == 0,"面料法线只出现在遮罩区域")

    let template = view.uvTemplate(part:nil)
    try check(template?.width == W && template?.height == W,"导出与原贴图同尺寸的 UV 模板")

    view.dress(Outfit(),items:items)
    try check(head.childNodes.allSatisfy { $0.name != "accessory" },"取消饰品后从骨骼移除")
    let restoreDeadline = Date().addingTimeInterval(30)
    while !(body(view)?.diffuse.contents is NSImage) && Date() < restoreDeadline { RunLoop.main.run(until:Date().addingTimeInterval(0.05)) }
    try check(body(view)?.diffuse.contents is NSImage && cgImage(body(view)?.normal.contents) == nil &&
              cgImage(body(view)?.specular.contents) == nil,"脱下后恢复原贴图")
    try files.removeItem(at:library.wardrobeFolder(profile))
    try? files.removeItem(at:source)
}
