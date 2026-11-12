#import "/templates/tola.typ": tola-page
#import "/lib/copy.typ": en, de

// Set to the App Store (or TestFlight) URL when there is one.
#let store-url = none

// Screenshot names with NAME.png plus NAME-408.webp and NAME-816.webp.
// shot-root identifies the capture language explicitly (screenshots/de or screenshots/en).
// Add a name here after generating all three assets. Others show a placeholder.
#let screenshot-names = ("recipe", "library")

#let el(tag, cls, body, ..attrs) = html.elem(tag, attrs: (class: cls, ..attrs.named()), body)

#let phone(name, alt, shot-root, eager: false) = el("figure", "phone")[
  #if name in screenshot-names {
    html.picture[
      #html.elem("source", attrs: (
        type: "image/webp",
        srcset: shot-root + "/" + name + "-408.webp 408w, "
          + shot-root + "/" + name + "-816.webp 816w",
        sizes: "(max-width: 52rem) 14rem, 17rem",
      ))
      #html.img(
        src: shot-root + "/" + name + ".png",
        alt: alt,
        width: 816,
        height: 1770,
        loading: if eager { "eager" } else { "lazy" },
        decoding: "async",
        fetchpriority: if eager { "high" } else { auto },
      )
    ]
  } else {
    el("div", "phone-empty")[
      #html.span[Screenshot]
      #html.code[#(name + ".png")]
    ]
  }
]

#let cta(c, cls: "") = {
  if store-url == none {
    el("span", "btn btn-soon " + cls)[#c.cta-soon]
  } else {
    html.a(class: "btn btn-primary " + cls, href: store-url)[#c.cta-get]
  }
}

#let render(c, other-href, shot-root) = {
  let sections = c.features
  show: tola-page.with(
    title: c.title,
    summary: c.description,
    head: [
      #html.meta(charset: "utf-8")
      #html.title[#c.title]
      #html.meta(name: "description", content: c.description)
      #html.meta(name: "viewport", content: "width=device-width, initial-scale=1")
      #html.meta(name: "theme-color", content: "#FBF7EF")
      #html.link(rel: "icon", type: "image/png", href: "/assets/favicon.png")
      #html.elem("link", attrs: (rel: "apple-touch-icon", href: "/assets/apple-touch-icon.png"))
      #html.link(rel: "alternate", hreflang: "en", href: "/")
      #html.link(rel: "alternate", hreflang: "de", href: "/de/")
      #html.elem("meta", attrs: (property: "og:title", content: c.title))
      #html.elem("meta", attrs: (property: "og:description", content: c.description))
      #html.elem("meta", attrs: (property: "og:image", content: "https://alexanderkoller.github.io/romanesco/assets/icon-512.png"))
    ],
  )

  // ---- Header -------------------------------------------------------------
  el("header", "top")[
    #el("div", "wrap top-inner")[
      #el("div", "brand-slot")[
        #html.a(class: "brand", href: if c.lang == "de" { "/de/" } else { "/" })[
          #html.span(class: "brand-icon")[#html.img(src: "/assets/icon-512.png", alt: "", width: 36, height: 36)]
          #html.span[Romanesco]
        ]
      ]
      #el("nav", "top-nav", aria-label: "Main")[
        #html.a(href: "#features")[#c.nav.features]
        #html.a(href: "#download")[#c.nav.download]
        #html.a(href: if c.lang == "de" { "/de/datenschutz/" } else { "/privacy/" })[#c.nav.privacy]
        #html.a(class: "lang", href: other-href, hreflang: if c.lang == "de" { "en" } else { "de" })[#c.switch-label]
      ]
    ]
  ]

  el("main", "", id: "top")[

    // ---- Hero -------------------------------------------------------------
    #el("section", "hero")[
      #el("div", "wrap hero-grid")[
        #el("div", "hero-copy")[
          #html.p(class: "kicker")[#c.hero.kicker]
          #html.h1[#c.hero.title]
          #html.p(class: "lead")[#c.hero.lead]
          #el("div", "cta-row")[#cta(c)]
          #html.p(class: "fine")[#c.hero.note]
        ]
        #el("div", "hero-shot")[#phone("recipe", c.hero.shot-alt, shot-root, eager: true)]
      ]
    ]

    // ---- Features ---------------------------------------------------------
    #el("section", "features", id: "features")[
      #el("div", "wrap")[
        #html.h2(class: "section-title")[#sections.title]

        #el("article", "row")[
          #el("div", "row-text")[
            #html.h3[#sections.shared.title]
            #html.p[#sections.shared.body]
          ]
          #el("div", "row-visual")[#phone("library", sections.shared.shot-alt, shot-root)]
        ]

        #el("article", "row row-flip")[
          #el("div", "row-text")[
            #html.h3[#sections.shopping.title]
            #html.p[#sections.shopping.body]
          ]
          #el("div", "row-visual")[
            #el("div", "ledger", aria-hidden: "true")[
              #el("p", "illus-tag")[#c.illustration]
              #el("p", "ledger-label")[#sections.shopping.label]
              #el("ul", "ledger-list")[
                #for r in sections.shopping.rows {
                  html.li[#html.span(class: "src")[#r.at(0)] #html.span(class: "qty")[#r.at(1)]]
                }
              ]
              #el("p", "ledger-label ledger-label-result")[#sections.shopping.result-label]
              #el("ul", "ledger-list ledger-result")[
                #for r in sections.shopping.result {
                  html.li[#html.span(class: "src")[#r.at(0)] #html.span(class: "qty")[#r.at(1)]]
                }
              ]
            ]
          ]
        ]

        #el("article", "row")[
          #el("div", "row-text")[
            #html.h3[#sections.aisles.title]
            #html.p[#sections.aisles.body]
            #html.p(class: "demo-hint")[#sections.aisles.hint]
          ]
          #el("div", "row-visual")[
            #el("div", "aisles", data-aisles: "", data-up: sections.aisles.up, data-down: sections.aisles.down)[
              #el("p", "illus-tag")[#c.illustration]
              #el("div", "aisle-list")[
                #for a in sections.aisles.aisles {
                  el("div", "aisle-block", style: "--c:" + a.at(1))[
                    #el("div", "aisle-head")[
                      #el("span", "grip", aria-hidden: "true")[⋮⋮]
                      #html.span(class: "aisle-title")[#a.at(0)]
                      #html.span(class: "count")[#str(a.at(2).len())]
                      #el("span", "mv")[
                        #el("button", "mv-btn", type: "button", data-move: "-1", aria-label: sections.aisles.up)[↑]
                        #el("button", "mv-btn", type: "button", data-move: "1", aria-label: sections.aisles.down)[↓]
                      ]
                    ]
                    #el("ul", "aisle-items")[
                      #for i in a.at(2) { html.li[#html.span[#i.at(0)] #html.span(class: "qty")[#i.at(1)]] }
                    ]
                  ]
                }
              ]
            ]
          ]
        ]

        #el("article", "row row-flip")[
          #el("div", "row-text")[
            #html.h3[#sections.units.title]
            #html.p[#sections.units.body]
          ]
          #el("div", "row-visual")[
            #el("div", "ledger conv", aria-hidden: "true")[
              #el("p", "illus-tag")[#c.illustration]
              #el("div", "conv-head")[
                #html.span[#sections.units.label]
                #html.span[#sections.units.result-label]
              ]
              #for r in sections.units.rows {
                el("div", "conv-row")[
                  #el("div", "conv-pair")[
                    #html.span(class: "from")[#r.at(0)]
                    #html.span(class: "arrow")[→]
                    #html.span(class: "to")[#r.at(1)]
                  ]
                  #html.p(class: "conv-note")[#r.at(2)]
                ]
              }
            ]
          ]
        ]
      ]
    ]

    // ---- Import -----------------------------------------------------------
    #el("section", "import", id: "import")[
      #el("div", "wrap import-grid")[
        #html.h2[#c.migrate.title]
        #el("div", "import-body")[
          #html.p(class: "lead")[#c.migrate.lead]
          #el("div", "sources")[
            #html.span(class: "sources-label")[#c.migrate.sources-label]
            #for s in c.migrate.sources { html.span(class: "chip")[#s] }
          ]
          #el("ul", "ticks")[
            #for p in c.migrate.points { html.li[#p] }
          ]
        ]
      ]
    ]

    // ---- Privacy ----------------------------------------------------------
    #el("section", "privacy", id: "privacy")[
      #el("div", "wrap import-grid")[
        #html.h2[#c.privacy.title]
        #el("div", "import-body")[#html.p(class: "lead")[#c.privacy.body]]
      ]
    ]

    // ---- Closing ----------------------------------------------------------
    #el("section", "closing", id: "download")[
      #el("div", "wrap closing-inner")[
        #html.img(src: "/assets/icon-512.png", alt: "", width: 72, height: 72)
        #html.h2[#c.closing.title]
        #html.p[#c.closing.body]
        #cta(c, cls: "on-romanesco")
      ]
    ]
  ]

  // ---- Footer -------------------------------------------------------------
  el("footer", "foot")[
    #el("div", "wrap foot-inner")[
      #html.p[#c.footer.tagline]
      #el("div", "foot-links")[
        #html.a(href: if c.lang == "de" { "/de/datenschutz/" } else { "/privacy/" })[#c.footer.privacy]
        #html.a(href: if c.lang == "de" { "/de/impressum/" } else { "/imprint/" })[#c.footer.imprint]
        #html.a(href: other-href)[#c.switch-label]
      ]
    ]
  ]
}
