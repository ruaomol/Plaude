import SwiftUI

/// Editable, palette-indexed originals. Each character is one authored pixel;
/// dots are transparent. No generated bitmap or font icon enters this atlas.
struct ClawdItemSprite {
    let rows: [[Character]]
    let palette: [Character: UInt32]
    var width: Int { rows.map(\.count).max() ?? 0 }
    var height: Int { rows.count }
    init(_ drawing: String, _ palette: [Character: UInt32]) {
        rows = drawing.split(separator:"\n").map(Array.init)
        self.palette = palette
        precondition(!rows.isEmpty && width <= 32 && height <= 24)
        precondition(rows.joined().allSatisfy { $0 == "." || palette[$0] != nil }, "Unknown pixel pigment")
    }
}

struct ClawdSpriteLayer {
    let sprite: ClawdItemSprite
    let x: Int
    let y: Int
    var opacity: Double = 1
}

struct ClawdSpriteStage: View {
    let layers: [ClawdSpriteLayer]
    var motion=ClawdDreamMotion()
    var columns = 32
    var rows = 24
    @Environment(\.displayScale) private var displayScale
    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context,size in
            // Integer device pixels keep equal pixel widths on mixed displays.
            let rawUnit=min(size.width/CGFloat(columns),size.height/CGFloat(rows))
            let u = max(1,floor(rawUnit*displayScale))/displayScale
            let x0 = ((size.width-CGFloat(columns)*u)*displayScale/2).rounded()/displayScale
            let y0 = ((size.height-CGFloat(rows)*u)*displayScale/2).rounded()/displayScale
            context.translateBy(x:size.width/2+motion.x*u,y:size.height/2+motion.y*u)
            context.rotate(by:.degrees(motion.rotation))
            context.translateBy(x:-size.width/2,y:-size.height/2)
            for layer in layers {
                for (y,line) in layer.sprite.rows.enumerated() {
                    var x = 0
                    while x < line.count {
                        let pigment = line[x]; var end = x+1
                        while end < line.count && line[end] == pigment { end += 1 }
                        if let rgb = layer.sprite.palette[pigment] {
                            let color = Color(.sRGB,red:Double((rgb>>16)&255)/255,green:Double((rgb>>8)&255)/255,blue:Double(rgb&255)/255,opacity:layer.opacity)
                            let left=x0+CGFloat(layer.x+x)*u,top=y0+CGFloat(layer.y+y)*u
                            let right=x0+CGFloat(layer.x+end)*u,bottom=top+u
                            let rect=CGRect(x:left,y:top,width:right-left,height:bottom-top)
                            context.fill(Path(rect),with:.color(color))
                        }
                        x = end
                    }
                }
            }
        }.accessibilityHidden(true)
    }
}

enum ClawdItemArt {
    // One north-west light, warm paper and honest material planes. Dark pixels
    // describe recesses and contact shadows, never a uniform icon outline.
    private static let pigments: [Character:UInt32] = [
        "w":0xfaf9f5, "p":0xe8e3d8, "s":0xcfc6b7, "d":0xa99c89,
        "t":0xd97757, "c":0xb66d52, "r":0x8c5e49, "h":0xf0b99e,
        "g":0xd9b978, "l":0xf2dba8, "b":0xb39160,
        "i":0x53534b, "o":0x33352f, "v":0x747467,
        "a":0xaab69b, "e":0x7f9076, "f":0xcbd1b9
    ]
    private static func sprite(_ rows:String)->ClawdItemSprite { .init(rows,pigments) }
    private static func cels(_ drawing:String, _ changes:[[(Int,Int,Character)]])->[ClawdItemSprite] {
        let base=sprite(drawing)
        return changes.map { edits in
            var rows=base.rows
            for (x,y,color) in edits {
                precondition(y >= 0 && y < rows.count && x >= 0 && x < rows[y].count)
                rows[y][x]=color
            }
            return ClawdItemSprite(rows.map { String($0) }.joined(separator:"\n"),pigments)
        }
    }

    // A small linen purse and two resting coins, with a separate turning coin.
    static let purse=sprite("""
        ..........rrr
        ........rhhlcr
        .......rhhhlccr
        ........rrcccr
        .......psppsssd
        ......pwwwpppssd
        .....pwwwppppsssd
        .....pwwpppppsssd
        .....pwppppppsssd
        ......pppppssssd
        .......ssssssdd
        ..gllllgbdddddd
        .gllllggbb
        .gbbbbggbb
        ..bbbbb..
        """)
    static let coin:[ClawdItemSprite] = [
        "..bggb..\n.blwwlg.\nglwgglgb\nglggglgb\nglgwglgb\n.blgglb.\n..bbbb..",
        "...bgb..\n..glwgb.\n..glggb.\n..glggb.\n..glwgb.\n..glggb.\n...bbb..",
        "....gb..\n....lgb.\n....lgb.\n....lgb.\n....lgb.\n....ggb.\n....bb..",
        "..bgb...\n.bglwg..\n.bgglg..\n.bgglg..\n.bgwlg..\n.bgglg..\n..bbb..."
    ].map(sprite)

    // An elliptical lip, recessed coffee, glazed wall and a real inset handle.
    static let cup=sprite("""
        ....sppppppps
        ..spwwwwwwwwps
        .pwwrrrccccrwpd
        .pwrcccccccrwpd
        .pwwppppppppwpdppp
        .pwwwwwwwwwwpspwwps
        .pwwwwwwwwwwpsp..ps
        .pwwhhhhpppppsp..sd
        ..pwhhttttpppsppsd
        ..pwwtttccpppsddd
        ...pwwppppppsd
        ....pppppsssd
        ..sppppppppppps
        .pwwwwppppppppssd
        ..pppppppppsssdd
        ....ssssssddd
        """)
    static let steam:[ClawdItemSprite] = [
        "...p....\n..p.....\n..s.....\n...s..p.\n...p..s.",
        "..p.....\n..p..p..\n...s..p.\n...s..s.\n..p..s..",
        "..p..p..\n...p..p.\n...s..s.\n..s..s..\n..p..p..",
        "...p..p.\n...p..p.\n..s..s..\n..s..s..\n...p..p.",
        "....p...\n...p..p.\n..s..s..\n..s..s..\n...p..p.",
        "........\n...p..p.\n...s..s.\n...s..s.\n..p..p.."
    ].map(sprite)

    // A scalloped butter biscuit on folded paper. A crumb breaks off and rests.
    static let biscuit=sprite("""
        .....glllgg
        ...glwwllglgb
        ..glwllrllllgb
        .glwlllrrllllgb
        .glwlrlllllrllgb
        glwllrrllllrrlgb
        glwlllllrlllllgb
        gllllllrrlllllgb
        .gllrrllllrrllgb
        .gllrllllllrllgb
        ..ggllllllgggb
        ...bbbbbbbbbb
        .pwwwppppppppps
        pwwwwwwppppppssd
        .ppwwwwwwpppssd
        ...ppppppsssd
        .....ssssdd
        """)
    static let crumb:[ClawdItemSprite] = [
        "gl\nbb", "lg\nbb", "gg\nbb", "gl\nbb"
    ].map(sprite)

    // Warm walnut record player. Its recessed record has a moving groove/glint;
    // the brass arm lifts and settles during the long, quiet loop.
    static let turntable:[ClawdItemSprite] = cels("""
        ...glllllllllllllg
        ..gllwwllllllllllgb
        .gllllllggggggggggbb
        glggggggggggggggggbb
        g...viiiiiv...ggggbb
        g..vioooooiv..bgggbb
        g.viooovoooiv.bgggbb
        g.vioogllooiv.bgggbb
        g.vioogtlooiv.bgggbb
        g..vioooooiv..bgggbb
        g...viiiiiv...bgggbb
        hhhhhhhhhhhhhhhhccr
        htttttttttttttttccr
        ttttttccctttttttccr
        cccccccccccccccccrr
        .rr............rr
        """, [
            [(5,5,"s"),(6,5,"v"),(12,8,"g"),(12,9,"g"),(11,10,"b")],
            [(7,4,"s"),(8,4,"v"),(12,8,"g"),(12,9,"g"),(11,10,"b")],
            [(10,5,"s"),(11,5,"v"),(12,8,"g"),(12,9,"g"),(11,10,"b")],
            [(11,8,"s"),(11,9,"v"),(12,8,"g"),(12,9,"g"),(11,10,"b")],
            [(8,10,"s"),(9,10,"v"),(12,8,"g"),(12,9,"g"),(11,10,"b")],
            [(5,9,"s"),(5,8,"v"),(12,8,"g"),(12,9,"g"),(11,10,"b")]
        ])

    // A thick cotton envelope, folded edges and a raised terracotta wax seal.
    static let letter:[ClawdItemSprite] = cels("""
        .ppppppppppppppppps
        pwwwwwwwwwwwwwwwwpsd
        pwwpwwwwwwwwwwpwwpsd
        pwwwpwwwwwwwwpwwwpsd
        pwwwwpwwwwwwpwwwwpsd
        pwwwwwppttppwwwwwpsd
        pwwwwwthhhtwwwwwwpsd
        pwwwwwthhttwwwwwwpsd
        pwwwwppctccppwwwwpsd
        pwwwpwwwrrwwwpwwwpsd
        pwwpwwwwwwwwwwpwwpsd
        pwpwwwwwwwwwwwwpwpsd
        .pppppppppppppppssd
        ..ssssssssssssssdd
        """, [[],[(8,6,"w"),(9,6,"h")],[(8,6,"p"),(9,6,"h")],[(8,6,"h"),(9,6,"t")]])
    static let tenderHeart:[ClawdItemSprite] = [
        ".h.h.\nhhhht\n.hhtt\n..tc.",
        ".h.h.\nhhhht\n.hhtt\n..tc.",
        ".....\n.h.h.\n.hht.\n..t..",
        ".....\n.....\n..h..\n....."
    ].map(sprite)

    // A cloth-bound volume; separate authored paper cels turn across the gutter.
    static let volume=sprite("""
        ....ppppp.....ppppp
        ..ppwwwwwpp.ppwwwwwps
        .pwwwwwwwwwpwwwwwwwwps
        apwwwwwwwwwpwwwwwwwwpsa
        apwwssswwwwpwwwssswwpsa
        apwwwwwwwwwpwwwwwwwwpsa
        apwwsssswwwpwwsssswwpsa
        apwwwwwwwwwpwwwwwwwwpsa
        apwwssswwwwpwwwssswwpsa
        apwwwwwwwwwpwwwwwwwwpsa
        appwwwwwwwwpwwwwttwwpsa
        aapppppppppsppppttppssa
        .aaaaaaaeeeaeeeeccceea
        ..eeeeeeeee.eeeeeeeee
        """)
    static let page:[ClawdItemSprite] = [
        "...........\n...........\n...........\n...........\n...........\n...........\n...........\n...........\n...........\n...........",
        ".........pp\n.......ppww\n......pwwww\n.....pwwwww\n.....pwwwww\n.....pwwwww\n......pwwww\n.......pwww\n........pww\n.........pp",
        "......ps...\n.....pws...\n....pwws...\n...pwwws...\n...pwwws...\n...pwwws...\n....pwws...\n.....pws...\n......ps...\n.......s...",
        "....pp.....\n...pwwp....\n..pwwwp....\n.pwwwwp....\n.pwwwwp....\n.pwwwwp....\n..pwwwp....\n...pwwp....\n....pp.....\n.....s.....",
        "pp.........\nwwpp.......\nwwwwp......\nwwwwwp.....\nwwwwwp.....\nwwwwwp.....\nwwwwp......\nwwwp.......\nwwp........\npp........."
    ].map(sprite)

    // Porcelain crescent night-light with a brass stem and weighted base.
    static let lamp:[ClawdItemSprite] = cels("""
        .......pwwp
        .....pwwlp
        ....pwwlp
        ...pwwlp
        ..pwwlp
        ..pwwlp
        .pwwwlp
        .pwwwlp
        .pwwwlp.....p
        ..pwwwlp...pwp
        ..pwwwwlpppwwp
        ...pwwwwllwwpd
        ....ppwwwwwpd
        ......ppppsd
        ........gb
        ........gb
        .....glllllgb
        ....bgggggggbb
        .....bbbbbbb
        """, [[],[(7,1,"w"),(6,2,"w"),(4,11,"w")],[(7,1,"l"),(6,2,"l"),(4,11,"l")],[(7,1,"p"),(6,2,"p"),(4,11,"p")]])

    // A shallow glazed dish and brass soap wand; bubbles rise from the wet loop.
    static let soapDish=sprite("""
        ....spppppppps
        ..spwwwwwwwwwps
        .pwwfffffppppwps
        .pwfffffffffppsd
        ..pppppppppsssd
        ...sssssssddd
        """)
    static let wand=sprite("""
        ..ggg
        .gl..b
        .g...b
        ..bbb
        ...gb
        ...gb
        ...gb
        ...gb
        ....b
        """)
    static let soap:[ClawdItemSprite] = [
        "..ppp..\n.pw..p.\npw....s\np.....s\np.....s\n.s...s.\n..sss..",
        "..ppp..\n.pw..p.\npw....s\np.....s\np....ps\n.s..ps.\n..sss..",
        "..ppp..\n.pw..p.\npw....s\np.....s\np....ps\n.s...s.\n..sss..",
        "..p.p..\n.p...p.\np......\n......s\np......\n.....s.\n..s.s.."
    ].map(sprite)

    // A little glass jar, cork lid, and brass star captured behind glass.
    static let starJar:[ClawdItemSprite] = cels("""
        .....bggggggb
        ....gllllllllb
        .....bbbbbbbb
        .....spppppps
        ....pwwppppwps
        ...pw.......wps
        ..pw.........wps
        ..pw....l....wps
        ..pw...lgl...wps
        ..pw.llgggll.wps
        ..pw..lgggl..wps
        ..pw..lg.gl..wps
        ..pw.........wps
        ..pw...g.....wps
        ..pw.g...g...wps
        ...psppppppppsd
        ....ssssssssd
        """, [[],[(8,8,"w"),(6,10,"l"),(9,14,"l")],[(8,8,"g"),(6,10,"g"),(7,14,"l")],[(8,8,"l"),(6,10,"w"),(9,14,"g")]])

    // Sage leaves, a warm glazed pot and a shaded soil lip. Leaves flex at the
    // stem instead of moving the whole plant as a pictogram.
    static let planter=sprite("""
        .spppppppps
        pwwrrccrrwps
        pwpccccccpsd
        .pwwtttttpsd
        .pwwtttttpsd
        ..pwwtttpsd
        ..pwwtttpsd
        ...pppppsd
        ....sssdd
        """)
    static let foliage:[ClawdItemSprite] = [
        "..........ff..\n.........fae..\n..ffaa...ae...\n..faaaee.ae...\n...aaaeeeae...\n.....eeeae....\n......eaeefff.\n......eaeaaae.\n...fffeaaaae..\n..faaaeeeee...\n...aaaeeae....\n.....eeeae....\n.......eae....",
        "..........ff..\n.........fae..\n...ffaa..ae...\n...faae..ae...\n....aaeeeae...\n.....eeeae....\n......eae.fff.\n......eaeaaae.\n...fffeaaaae..\n..faaaeeeee...\n...aaaeeae....\n.....eeeae....\n.......eae....",
        "...........ff.\n..........fae.\n....ffaa..ae..\n....faae..ae..\n.....aaeeeae..\n......eeeae...\n.......eaeeff.\n.......eaeaae.\n....fffeaaae..\n...faaaeeee...\n....aaaeeae...\n......eeeae...\n........eae...",
        "..........ff..\n.........fae..\n...ffaa..ae...\n...faae..ae...\n....aaeeeae...\n.....eeeae....\n......eaeefff.\n......eaeaaae.\n...fffeaaaae..\n..faaaeeeee...\n...aaaeeae....\n.....eeeae....\n.......eae...."
    ].map(sprite)
}
