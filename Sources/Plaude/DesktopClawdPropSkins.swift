import Foundation

/// Replaces mismatched Clawd-only props (cowboy hat, cigarette, whiskey bottle,
/// construction hard hat, gangster gold chain/cigar, bulky wizard hat, delivery cap,
/// industrial headphones, plain mug) in memory with cohesive, character-matched pixel
/// props for Codex (GPT 龙娘) and Antigravity (棱镜猫). Never touches disk assets.
enum DesktopClawdPropSkins {
    static func apply(_ svg: String, skin: ClawdProviderSkin) -> String {
        guard skin != .plaude else { return svg }
        let needsXML = svg.contains("class=\"od-hat\"")
            || svg.contains("id=\"helmet\"")
            || svg.contains("id=\"chain\"")
            || svg.contains("id=\"wizard-hat-fit\"")
            || svg.contains("class=\"cap-sway\"")
            || svg.contains("class=\"earcup-left\"")
            || svg.contains("class=\"glasses-fly\"")
            || svg.contains("id=\"coffee-fill-wipe\"")
            || svg.contains("id=\"cup-front-shape\"")
            || svg.contains("class=\"call-hand\"")
            || svg.contains("class=\"headset\"")
            || svg.contains("data-screen-state=")
            || svg.contains("id=\"side-grip\"")
        guard needsXML, let doc = try? XMLDocument(xmlString: svg, options: .nodePreserveAll) else {
            return svg
        }

        if svg.contains("class=\"od-hat\"") {
            adaptOutlawBender(doc, skin: skin)
        }
        if svg.contains("id=\"helmet\"") {
            adaptWorkingBuilding(doc, skin: skin)
        }
        if svg.contains("id=\"chain\"") {
            adaptWorkingBoss(doc, skin: skin)
        }
        if svg.contains("id=\"wizard-hat-fit\"") {
            adaptWorkingWizard(doc, skin: skin)
        }
        if svg.contains("class=\"cap-sway\"") {
            adaptWorkingCarrying(doc, skin: skin)
        }
        if svg.contains("class=\"earcup-left\"") {
            adaptHeadphonesGroove(doc, skin: skin)
        }
        if svg.contains("class=\"glasses-fly\"") {
            adaptAboutHero(doc, skin: skin)
        }
        if svg.contains("id=\"coffee-fill-wipe\"") || svg.contains("id=\"cup-front-shape\"") {
            adaptCoffeeMug(doc, skin: skin)
        }
        if svg.contains("class=\"call-hand\"") {
            adaptCallHandset(doc, skin: skin)
        }
        if svg.contains("class=\"headset\"") {
            adaptCallMusicHeadset(doc, skin: skin)
        }
        if svg.contains("data-screen-state=") {
            adaptScreenShareWindow(doc, skin: skin)
        }
        if svg.contains("id=\"side-grip\"") {
            adaptSideFloatingLens(doc, skin: skin)
        }
        return doc.xmlString
    }

    // MARK: - XML Helpers

    private static func firstElement(_ doc: XMLDocument, xpath: String) -> XMLElement? {
        (try? doc.nodes(forXPath: xpath))?.first as? XMLElement
    }

    private static func elements(_ doc: XMLDocument, xpath: String) -> [XMLElement] {
        ((try? doc.nodes(forXPath: xpath)) ?? []).compactMap { $0 as? XMLElement }
    }

    private static func setChildren(of element: XMLElement, svgFragment: String) {
        let wrapped = "<g xmlns=\"http://www.w3.org/2000/svg\">\(svgFragment)</g>"
        guard let parsed = try? XMLDocument(xmlString: wrapped, options: .nodePreserveAll),
              let children = parsed.rootElement()?.children else { return }
        element.setChildren(children.map { $0.copy() as! XMLNode })
    }

    private static func recolorSubtree(_ element: XMLElement, map: [String: String]) {
        for attrName in ["fill", "stroke"] {
            if let attr = element.attribute(forName: attrName),
               let current = attr.stringValue?.uppercased(),
               let replacement = map[current] {
                attr.stringValue = replacement
            }
        }
        for child in element.children ?? [] {
            if let childEl = child as? XMLElement {
                recolorSubtree(childEl, map: map)
            }
        }
    }

    // MARK: - 1. clawd-outlaw-bender.svg (Cowboy hat + cig + whiskey -> Character star/prism gear)

    private static func adaptOutlawBender(_ doc: XMLDocument, skin: ClawdProviderSkin) {
        if let hat = firstElement(doc, xpath: "//*[local-name()='g' and @class='od-hat']") {
            switch skin {
            case .codexDragon:
                // Starlight horn ribbons & forehead star crest — keeps both dragon horns 100% uncovered.
                setChildren(of: hat, svgFragment: """
                <rect x="0.8" y="4.8" width="2.4" height="0.7" fill="#6474FC"/>
                <rect x="0.2" y="5.3" width="1" height="1.1" fill="#8FA0FF"/>
                <rect x="11.8" y="4.8" width="2.4" height="0.7" fill="#6474FC"/>
                <rect x="13.8" y="5.3" width="1" height="1.1" fill="#8FA0FF"/>
                <rect x="4" y="5.2" width="7" height="0.6" fill="#A2ACFD"/>
                <rect x="7" y="4.7" width="1" height="1.2" fill="#465AF4"/>
                <rect x="6.5" y="5.1" width="2" height="0.5" fill="#E0E7FF"/>
                """)
            case .antigravityCat:
                // Sleek cyber-prism forehead visor sitting right below cat ears.
                setChildren(of: hat, svgFragment: """
                <rect x="2" y="5.2" width="11" height="1" fill="#2A1B54"/>
                <rect x="3" y="5.3" width="4" height="0.8" fill="#38BDF8"/>
                <rect x="8" y="5.3" width="4" height="0.8" fill="#E879F9"/>
                <rect x="7" y="5.4" width="1" height="0.6" fill="#C4B5FD"/>
                <rect x="3.5" y="5.4" width="1.2" height="0.3" fill="#FFFFFF" opacity="0.8"/>
                <rect x="8.5" y="5.4" width="1.2" height="0.3" fill="#FFFFFF" opacity="0.8"/>
                """)
            case .plaude:
                break
            }
        }

        if let cig = firstElement(doc, xpath: "//*[local-name()='g' and @class='od-cig']") {
            switch skin {
            case .codexDragon:
                // Starlight candy/wand stick with floating cobalt-lavender stardust.
                setChildren(of: cig, svgFragment: """
                <rect x="12" y="11" width="2.8" height="0.8" fill="#E0E7FF"/>
                <g class="bd-ember">
                  <rect x="14.8" y="10.7" width="1.3" height="1.3" fill="#6474FC"/>
                  <rect x="15.1" y="11" width="0.7" height="0.7" fill="#C7D2FE" class="bd-ember-hot"/>
                </g>
                <rect x="14.2" y="9.3" width="0.8" height="0.8" fill="#8FA0FF" class="bd-smoke bd-s1"/>
                <rect x="14.5" y="7.4" width="0.7" height="0.7" fill="#C4B5FD" class="bd-smoke bd-s2"/>
                """)
            case .antigravityCat:
                // Neon prism stylus stick with floating cyan/magenta pixel sparks.
                setChildren(of: cig, svgFragment: """
                <rect x="12" y="11" width="2.8" height="0.8" fill="#3B256B"/>
                <g class="bd-ember">
                  <rect x="14.8" y="10.8" width="1.2" height="1.2" fill="#38BDF8"/>
                  <rect x="15.1" y="11" width="0.7" height="0.7" fill="#E879F9" class="bd-ember-hot"/>
                </g>
                <rect x="14.2" y="9.3" width="0.8" height="0.8" fill="#38BDF8" class="bd-smoke bd-s1"/>
                <rect x="14.5" y="7.4" width="0.7" height="0.7" fill="#E879F9" class="bd-smoke bd-s2"/>
                """)
            case .plaude:
                break
            }
        }

        if let bottle = firstElement(doc, xpath: "//*[local-name()='g' and @class='bd-bottle']") {
            switch skin {
            case .codexDragon:
                // Luminous starlight mana potion bottle.
                setChildren(of: bottle, svgFragment: """
                <rect x="14.8" y="8.2" width="2.4" height="3.8" fill="#465AF4"/>
                <rect x="15.1" y="8.6" width="1.8" height="2.4" fill="#8FA0FF"/>
                <rect x="15.5" y="6.6" width="1" height="1.6" fill="#E0E7FF"/>
                <rect x="15.4" y="6.2" width="1.2" height="0.6" fill="#C4B5FD"/>
                <rect x="15.5" y="9.2" width="1" height="1" fill="#FFFFFF" opacity="0.85"/>
                """)
            case .antigravityCat:
                // Cyber prism energy canister.
                setChildren(of: bottle, svgFragment: """
                <rect x="14.8" y="8" width="2.4" height="4" fill="#2A1B54"/>
                <rect x="15.2" y="8.5" width="1.6" height="1.4" fill="#38BDF8"/>
                <rect x="15.2" y="9.9" width="1.6" height="1.4" fill="#E879F9"/>
                <rect x="15.4" y="6.8" width="1.2" height="1.2" fill="#7C3AED"/>
                <rect x="15.6" y="7" width="0.8" height="0.5" fill="#C4B5FD"/>
                """)
            case .plaude:
                break
            }
        }
    }

    // MARK: - 2. clawd-working-building.svg (Hard hat + anvil + hammer -> Star/Prism forge)

    private static func adaptWorkingBuilding(_ doc: XMLDocument, skin: ClawdProviderSkin) {
        if let helmet = firstElement(doc, xpath: "//*[@id='helmet']") {
            helmet.attribute(forName: "transform")?.stringValue = "translate(0 0)"
            switch skin {
            case .codexDragon:
                // Sleek star-crystal crafting goggles resting cleanly at forehead y=5.1..6.6 (horns 100% free!).
                setChildren(of: helmet, svgFragment: """
                <rect x="2" y="5.5" width="11" height="0.9" fill="#5248B2"/>
                <rect x="3" y="5" width="3.5" height="1.9" fill="#6474FC"/>
                <rect x="3.5" y="5.4" width="2.5" height="1.1" fill="#BAE6FD"/>
                <rect x="3.8" y="5.5" width="0.9" height="0.4" fill="#FFFFFF"/>
                <rect x="8.5" y="5" width="3.5" height="1.9" fill="#6474FC"/>
                <rect x="9" y="5.4" width="2.5" height="1.1" fill="#BAE6FD"/>
                <rect x="9.3" y="5.5" width="0.9" height="0.4" fill="#FFFFFF"/>
                <rect x="6.5" y="5.5" width="2" height="0.8" fill="#A2ACFD"/>
                """)
            case .antigravityCat:
                // Translucent cyber HUD builder visor below cat ears (y=5.4..6.8).
                setChildren(of: helmet, svgFragment: """
                <rect x="2" y="5.4" width="11" height="1.2" fill="#2A1B54"/>
                <rect x="2.6" y="5.6" width="4.6" height="0.8" fill="#38BDF8" opacity="0.9"/>
                <rect x="7.8" y="5.6" width="4.6" height="0.8" fill="#A855F7" opacity="0.9"/>
                <rect x="11.2" y="5.7" width="0.9" height="0.5" fill="#E879F9"/>
                <rect x="3.1" y="5.7" width="1.6" height="0.3" fill="#FFFFFF" opacity="0.85"/>
                """)
            case .plaude:
                break
            }
        }

        // Recolor anvil, hammer, hot-metal glow, and sparks.
        if let root = doc.rootElement() {
            switch skin {
            case .codexDragon:
                recolorSubtree(root, map: [
                    "#546E7A": "#4C51A8",
                    "#78909C": "#8FA0FF",
                    "#FF5252": "#6474FC",
                    "#FFF59D": "#E0F2FE",
                    "#FFC107": "#9CA6FC",
                    "#795548": "#8F88DA",
                    "#9E9E9E": "#C7D2FE"
                ])
            case .antigravityCat:
                recolorSubtree(root, map: [
                    "#546E7A": "#2E1A5C",
                    "#78909C": "#6D28D9",
                    "#FF5252": "#38BDF8",
                    "#FFF59D": "#E879F9",
                    "#FFC107": "#38BDF8",
                    "#795548": "#4C1D95",
                    "#9E9E9E": "#C4B5FD"
                ])
            case .plaude:
                break
            }
        }
    }

    // MARK: - 3. clawd-working-typing-boss.svg (Gold chain + $ coin + shades + cigar -> Star/Prism tech gear)

    private static func adaptWorkingBoss(_ doc: XMLDocument, skin: ClawdProviderSkin) {
        if let chain = firstElement(doc, xpath: "//*[@id='chain']") {
            chain.attribute(forName: "stroke")?.stringValue = skin == .codexDragon ? "#9CA6FC" : "#C084FC"
            chain.attribute(forName: "stroke-width")?.stringValue = "0.13"
        }

        if let coin = firstElement(doc, xpath: "//*[@id='coin']") {
            coin.attribute(forName: "transform")?.stringValue = "translate(11.3 11.1) scale(0.22)"
            switch skin {
            case .codexDragon:
                // Glowing cobalt 7-lobe cloud / star emblem pendant.
                setChildren(of: coin, svgFragment: """
                <rect x="4" y="1" width="6" height="12" fill="#465AF4"/>
                <rect x="1" y="4" width="12" height="6" fill="#465AF4"/>
                <rect x="2" y="2" width="10" height="10" fill="#6474FC"/>
                <rect x="4" y="4" width="6" height="6" fill="#A2ACFD"/>
                <rect x="6" y="5" width="2" height="4" fill="#FFFFFF"/>
                <rect x="5" y="6" width="4" height="2" fill="#FFFFFF"/>
                """)
            case .antigravityCat:
                // Glowing prism diamond pendant.
                setChildren(of: coin, svgFragment: """
                <rect x="6" y="0" width="2" height="14" fill="#7C3AED"/>
                <rect x="4" y="3" width="6" height="8" fill="#A855F7"/>
                <rect x="2" y="5" width="10" height="4" fill="#6D28D9"/>
                <rect x="5" y="4" width="2" height="6" fill="#38BDF8"/>
                <rect x="7" y="4" width="2" height="6" fill="#E879F9"/>
                """)
            case .plaude:
                break
            }
        }

        if let glasses = firstElement(doc, xpath: "//*[@id='glasses']") {
            switch skin {
            case .codexDragon:
                setChildren(of: glasses, svgFragment: """
                <g fill="#465AF4">
                  <rect x="0" y="0" width="19" height="1"/>
                  <rect x="0" y="1" width="8" height="3"/>
                  <rect x="11" y="1" width="8" height="3"/>
                  <rect x="1" y="4" width="6" height="1"/>
                  <rect x="12" y="4" width="6" height="1"/>
                </g>
                <g fill="#8FA0FF">
                  <rect x="1" y="1" width="6" height="2"/>
                  <rect x="12" y="1" width="6" height="2"/>
                </g>
                <g fill="#E0F2FE">
                  <rect x="5" y="1" width="1" height="1"/>
                  <rect x="4" y="2" width="1" height="1"/>
                  <rect x="16" y="1" width="1" height="1"/>
                  <rect x="15" y="2" width="1" height="1"/>
                </g>
                """)
            case .antigravityCat:
                setChildren(of: glasses, svgFragment: """
                <g fill="#1E1238">
                  <rect x="0" y="0" width="19" height="1"/>
                  <rect x="0" y="1" width="8" height="3"/>
                  <rect x="11" y="1" width="8" height="3"/>
                  <rect x="1" y="4" width="6" height="1"/>
                  <rect x="12" y="4" width="6" height="1"/>
                </g>
                <g fill="#38BDF8">
                  <rect x="1" y="1" width="6" height="1"/>
                  <rect x="4" y="2" width="2" height="1"/>
                </g>
                <g fill="#E879F9">
                  <rect x="12" y="1" width="6" height="1"/>
                  <rect x="15" y="2" width="2" height="1"/>
                </g>
                """)
            case .plaude:
                break
            }
        }

        if let cigar = firstElement(doc, xpath: "//*[@id='cigarette-rotor']") {
            // Sleek luminous stylus instead of cigar.
            switch skin {
            case .codexDragon:
                setChildren(of: cigar, svgFragment: """
                <rect x="1" y="10.1" width="1" height="0.8" fill="#5248B2"/>
                <rect x="2" y="10.1" width="3" height="0.8" fill="#E0E7FF"/>
                <rect x="5" y="10.1" width="1" height="0.8" fill="#6474FC">
                  <animate attributeName="fill" values="#6474FC;#9CA6FC;#E0F2FE;#6474FC" dur="2.4s" repeatCount="indefinite"/>
                </rect>
                """)
            case .antigravityCat:
                setChildren(of: cigar, svgFragment: """
                <rect x="1" y="10.1" width="1" height="0.8" fill="#3B256B"/>
                <rect x="2" y="10.1" width="3" height="0.8" fill="#7C3AED"/>
                <rect x="5" y="10.1" width="1" height="0.8" fill="#38BDF8">
                  <animate attributeName="fill" values="#38BDF8;#C084FC;#E879F9;#38BDF8" dur="2.4s" repeatCount="indefinite"/>
                </rect>
                """)
            case .plaude:
                break
            }
        }

        if let smoke = firstElement(doc, xpath: "//*[@id='codesmoke']") {
            smoke.attribute(forName: "fill")?.stringValue = skin == .codexDragon ? "#6474FC" : "#C084FC"
        }
    }

    // MARK: - 4. clawd-working-wizard.svg (Bulky wizard hat -> Floating Astral/Prism Halo)

    private static func adaptWorkingWizard(_ doc: XMLDocument, skin: ClawdProviderSkin) {
        if let hatFit = firstElement(doc, xpath: "//*[@id='wizard-hat-fit']") {
            hatFit.attribute(forName: "transform")?.stringValue = "translate(0, -1.35) translate(7.5, 4) scale(0.95) translate(-7.5, -4)"
            switch skin {
            case .codexDragon:
                // Floating starlight halo crown hovering cleanly ABOVE her horns.
                setChildren(of: hatFit, svgFragment: """
                <g class="hat-tilt">
                  <g class="hat-crown-magic">
                    <rect x="3" y="2" width="9" height="1" fill="#6474FC"/>
                    <rect x="2" y="1" width="2" height="1" fill="#8FA0FF"/>
                    <rect x="11" y="1" width="2" height="1" fill="#8FA0FF"/>
                    <rect x="4" y="1" width="7" height="1" fill="#C7D2FE"/>
                    <rect x="6" y="0" width="3" height="1" fill="#6474FC"/>
                    <rect x="7" y="-1" width="1" height="1" fill="#E0F2FE"/>
                    <g class="hat-stars-magic" fill="#FFFFFF">
                      <rect x="1" y="-1" width="1" height="1" fill="#A2ACFD"/>
                      <rect x="13" y="-1" width="1" height="1" fill="#A2ACFD"/>
                      <rect x="7" y="1" width="1" height="1"/>
                    </g>
                  </g>
                </g>
                """)
            case .antigravityCat:
                // Floating luminous prism arch halo hovering cleanly ABOVE her cat ears.
                setChildren(of: hatFit, svgFragment: """
                <g class="hat-tilt">
                  <g class="hat-crown-magic">
                    <rect x="6.5" y="-1.2" width="2" height="1" fill="#C4B5FD"/>
                    <rect x="5.5" y="-0.2" width="1.2" height="1.2" fill="#38BDF8"/>
                    <rect x="8.3" y="-0.2" width="1.2" height="1.2" fill="#E879F9"/>
                    <rect x="4.5" y="1" width="1.3" height="1.4" fill="#7C3AED"/>
                    <rect x="9.2" y="1" width="1.3" height="1.4" fill="#7C3AED"/>
                    <rect x="6.7" y="0.2" width="1.6" height="1.2" fill="#A855F7"/>
                    <g class="hat-stars-magic">
                      <rect x="2.2" y="0.5" width="1" height="1" fill="#38BDF8"/>
                      <rect x="11.8" y="0.5" width="1" height="1" fill="#E879F9"/>
                    </g>
                  </g>
                </g>
                """)
            case .plaude:
                break
            }
        }

        if let sparkles = firstElement(doc, xpath: "//*[@id='magic-sparkles']") {
            switch skin {
            case .codexDragon:
                recolorSubtree(sparkles, map: ["#FFF3A8": "#9CA6FC", "#DCC5FF": "#BAE6FD"])
            case .antigravityCat:
                recolorSubtree(sparkles, map: ["#FFF3A8": "#38BDF8", "#DCC5FF": "#E879F9"])
            case .plaude:
                break
            }
        }
    }

    // MARK: - 5. clawd-working-carrying.svg (Delivery cap & blue pack -> Character hairclip & styled satchel)

    private static func adaptWorkingCarrying(_ doc: XMLDocument, skin: ClawdProviderSkin) {
        if let cap = firstElement(doc, xpath: "//*[local-name()='g' and @class='cap-sway']") {
            switch skin {
            case .codexDragon:
                // Small star-wing pin nestled beside the left horn (zero horn clash!).
                setChildren(of: cap, svgFragment: """
                <rect x="3.4" y="5.1" width="2" height="0.8" fill="#6474FC"/>
                <rect x="4" y="4.6" width="0.8" height="1.8" fill="#A2ACFD"/>
                <rect x="4.1" y="5.2" width="0.6" height="0.6" fill="#FFFFFF"/>
                """)
            case .antigravityCat:
                // Sleek cyber prism clip beside left ear (both cat ears 100% free!).
                setChildren(of: cap, svgFragment: """
                <rect x="3.4" y="5.3" width="2.2" height="0.8" fill="#2A1B54"/>
                <rect x="3.7" y="5.4" width="0.8" height="0.6" fill="#38BDF8"/>
                <rect x="4.6" y="5.4" width="0.8" height="0.6" fill="#E879F9"/>
                """)
            case .plaude:
                break
            }
        }

        if let root = doc.rootElement() {
            switch skin {
            case .codexDragon:
                recolorSubtree(root, map: [
                    "#5C9CE6": "#9CA6FC",
                    "#3D7AC7": "#6474FC",
                    "#2D5FA5": "#465AF4",
                    "#FFD54F": "#E0F2FE"
                ])
            case .antigravityCat:
                recolorSubtree(root, map: [
                    "#5C9CE6": "#4C1D95",
                    "#3D7AC7": "#7C3AED",
                    "#2D5FA5": "#2E1065",
                    "#FFD54F": "#38BDF8"
                ])
            case .plaude:
                break
            }
        }
    }

    // MARK: - 6. clawd-headphones-groove.svg (Industrial blue headphones -> Star/Prism headphones)

    private static func adaptHeadphonesGroove(_ doc: XMLDocument, skin: ClawdProviderSkin) {
        if let band = firstElement(doc, xpath: "//*[local-name()='g' and @fill='#1D5C83']") {
            band.attribute(forName: "fill")?.stringValue = skin == .codexDragon ? "#7A72CE" : "#4C1D95"
            let shift = skin == .codexDragon ? "translate(0 -1.35)" : "translate(0 -1.1)"
            band.addAttribute(XMLNode.attribute(withName: "transform", stringValue: shift) as! XMLNode)
        }
        if let root = doc.rootElement() {
            switch skin {
            case .codexDragon:
                recolorSubtree(root, map: [
                    "#256891": "#465AF4",
                    "#2E7AA8": "#8FA0FF",
                    "#58A8D8": "#E0E7FF",
                    "#FFE066": "#9CA6FC"
                ])
            case .antigravityCat:
                recolorSubtree(root, map: [
                    "#256891": "#3B256B",
                    "#2E7AA8": "#7C3AED",
                    "#58A8D8": "#38BDF8",
                    "#FFE066": "#E879F9"
                ])
            case .plaude:
                break
            }
        }
    }

    // MARK: - 7. clawd-about-hero.svg (Deal-with-it shades -> Character shades)

    private static func adaptAboutHero(_ doc: XMLDocument, skin: ClawdProviderSkin) {
        if let glasses = firstElement(doc, xpath: "//*[local-name()='g' and @class='glasses-fly']") {
            switch skin {
            case .codexDragon:
                recolorSubtree(glasses, map: ["#000000": "#3B46B8", "#FFFFFF": "#E0F2FE"])
            case .antigravityCat:
                recolorSubtree(glasses, map: ["#000000": "#1D1138", "#FFFFFF": "#38BDF8"])
            case .plaude:
                break
            }
        }
    }

    // MARK: - 8. clawd-coffee-hand.svg & clawd-coffee-head-flip.svg (Mug finish)

    private static func adaptCoffeeMug(_ doc: XMLDocument, skin: ClawdProviderSkin) {
        guard let root = doc.rootElement() else { return }
        switch skin {
        case .codexDragon:
            recolorSubtree(root, map: [
                "#F4F4F6": "#F0F3FF",
                "#D7D7DC": "#D5DCFA",
                "#AFAFB8": "#A6AFE8",
                "#D97757": "#465AF4"
            ])
        case .antigravityCat:
            recolorSubtree(root, map: [
                "#F4F4F6": "#342754",
                "#D7D7DC": "#271D42",
                "#AFAFB8": "#5C458F",
                "#D97757": "#38BDF8"
            ])
        case .plaude:
            break
        }
    }

    // MARK: - 9. clawd-call-*.svg (Phone handset & signal arcs -> Character communicators)

    private static func appendChildren(to element: XMLElement, svgFragment: String) {
        let wrapped = "<g xmlns=\"http://www.w3.org/2000/svg\">\(svgFragment)</g>"
        guard let parsed = try? XMLDocument(xmlString: wrapped, options: .nodePreserveAll),
              let children = parsed.rootElement()?.children else { return }
        for child in children {
            element.addChild(child.copy() as! XMLNode)
        }
    }

    private static func adaptCallHandset(_ doc: XMLDocument, skin: ClawdProviderSkin) {
        guard let root = doc.rootElement() else { return }
        switch skin {
        case .codexDragon:
            // Sleek periwinkle-cobalt & snow-silver communicator with cyan status LED
            recolorSubtree(root, map: [
                "#77766F": "#4A5CE8",
                "#E7E4DA": "#E6EBFF",
                "#AAA79E": "#8FA0FF"
            ])
            if let hand = firstElement(doc, xpath: "//*[local-name()='g' and @class='call-hand']") {
                appendChildren(to: hand, svgFragment: """
                <rect x="13.5" y="8" width="0.8" height="0.8" fill="#67E8F9"/>
                """)
            }
        case .antigravityCat:
            // Obsidian-violet prism communicator with luminous lavender grilles & cyan prism gem
            recolorSubtree(root, map: [
                "#77766F": "#5B21B6",
                "#E7E4DA": "#EDE9FE",
                "#AAA79E": "#C084FC"
            ])
            if let hand = firstElement(doc, xpath: "//*[local-name()='g' and @class='call-hand']") {
                appendChildren(to: hand, svgFragment: """
                <rect x="13.5" y="8" width="0.8" height="0.8" fill="#67E8F9"/>
                """)
            }
        case .plaude:
            break
        }
    }

    // MARK: - 10. clawd-music-*.svg (Headset -> Character studio headphones + floating pixel notes)

    private static func adaptCallMusicHeadset(_ doc: XMLDocument, skin: ClawdProviderSkin) {
        guard let headset = firstElement(doc, xpath: "//*[local-name()='g' and @class='headset']") else { return }
        let isPaused = doc.rootElement()?.attribute(forName: "data-music-state")?.stringValue == "paused"
        switch skin {
        case .codexDragon:
            recolorSubtree(headset, map: [
                "#57554F": "#465AF4",
                "#817D73": "#9CA6FC",
                "#4B4943": "#3546C8",
                "#B6B0A3": "#E8ECFF",
                "#747168": "#E8C97E"
            ])
            if !isPaused {
                appendChildren(to: headset, svgFragment: """
                <g class="cdx-star-a">
                  <rect x="-3.1" y="1.6" width="0.8" height="2" fill="#6474FC"/>
                  <rect x="-3.7" y="3.1" width="1.1" height="0.8" fill="#6474FC"/>
                  <rect x="-3.1" y="1.2" width="1.4" height="0.6" fill="#9CA6FC"/>
                </g>
                <g class="cdx-star-b">
                  <rect x="16.4" y="1.5" width="0.8" height="1.8" fill="#E8C97E"/>
                  <rect x="15.8" y="2.8" width="1.1" height="0.7" fill="#E8C97E"/>
                </g>
                """)
            }
        case .antigravityCat:
            recolorSubtree(headset, map: [
                "#57554F": "#5B21B6",
                "#817D73": "#A78BFA",
                "#4B4943": "#3B1278",
                "#B6B0A3": "#EDE9FE",
                "#747168": "#67E8F9"
            ])
            if !isPaused {
                appendChildren(to: headset, svgFragment: """
                <g class="ag-prism-spark">
                  <rect x="-1.5" y="3" width="0.8" height="2" fill="#67E8F9"/>
                  <rect x="-2.1" y="4.5" width="1.1" height="0.8" fill="#67E8F9"/>
                  <rect x="-1.5" y="2.6" width="1.4" height="0.6" fill="#C4B5FD"/>
                </g>
                <g class="ag-prism-spark-b">
                  <rect x="15.8" y="2.2" width="0.8" height="1.8" fill="#E879F9"/>
                  <rect x="15.2" y="3.5" width="1.1" height="0.7" fill="#E879F9"/>
                </g>
                """)
            }
        case .plaude:
            break
        }
    }

    // MARK: - 11. clawd-screen-*.svg (Screen-share preview window -> Engine-tinted IDE frame)

    private static func adaptScreenShareWindow(_ doc: XMLDocument, skin: ClawdProviderSkin) {
        guard let window = firstElement(doc, xpath: "//*[local-name()='g' and @class='window']") else { return }
        switch skin {
        case .codexDragon:
            recolorSubtree(window, map: [
                "#B27D67": "#465AF4",
                "#F1EFE8": "#F5F7FF",
                "#DEDACF": "#E2E7FD",
                "#D5D1C5": "#CBD3FA",
                "#BCB7AA": "#99A5DF",
                "#817D73": "#505CA8",
                "#A29D91": "#7C88CE",
                "#C9C5BA": "#B8C2F4"
            ])
        case .antigravityCat:
            recolorSubtree(window, map: [
                "#B27D67": "#7C3AED",
                "#F1EFE8": "#F8F5FF",
                "#DEDACF": "#EAE1FD",
                "#D5D1C5": "#D6C6FA",
                "#BCB7AA": "#A793DC",
                "#817D73": "#5F46A8",
                "#A29D91": "#8C72CF",
                "#C9C5BA": "#C5B4F4"
            ])
        case .plaude:
            break
        }
    }

    // MARK: - 12. clawd-side-left/right.svg (Floating ball magnifying lens -> Character lens)

    private static func adaptSideFloatingLens(_ doc: XMLDocument, skin: ClawdProviderSkin) {
        guard let grip = firstElement(doc, xpath: "//*[@id='side-grip']") else { return }
        switch skin {
        case .codexDragon:
            recolorSubtree(grip, map: [
                "#77766F": "#4A5CE8",
                "#E7E4DA": "#C7D2FE",
                "#FCFCFB": "#EEF2FF"
            ])
        case .antigravityCat:
            recolorSubtree(grip, map: [
                "#77766F": "#6D28D9",
                "#E7E4DA": "#67E8F9",
                "#FCFCFB": "#F3EEFE"
            ])
        case .plaude:
            break
        }
    }
}
