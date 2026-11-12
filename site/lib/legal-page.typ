#import "/templates/tola.typ": tola-page

#let el(tag, cls, body, ..attrs) = html.elem(tag, attrs: (class: cls, ..attrs.named()), body)

#let page-head(title, description) = [
  #html.meta(charset: "utf-8")
  #html.title[#title]
  #html.meta(name: "description", content: description)
  #html.meta(name: "viewport", content: "width=device-width, initial-scale=1")
  #html.meta(name: "theme-color", content: "#FBF7EF")
  #html.link(rel: "icon", type: "image/png", href: "/assets/favicon.png")
  #html.elem("link", attrs: (rel: "apple-touch-icon", href: "/assets/apple-touch-icon.png"))
]

#let header(c, other-href) = el("header", "top")[
  #el("div", "wrap top-inner")[
    #html.a(class: "brand", href: c.home)[
      #html.span(class: "brand-icon")[#html.img(src: "/assets/icon-512.png", alt: "", width: 36, height: 36)]
      #html.span[Romanesco]
    ]
    #el("nav", "top-nav", aria-label: "Main")[
      #html.a(href: c.home + "#features")[#c.nav.features]
      #html.a(href: c.home + "#download")[#c.nav.download]
      #html.a(href: if c.lang == "de" { "/de/datenschutz/" } else { "/privacy/" })[#c.nav.privacy]
      #html.a(class: "lang", href: other-href, hreflang: if c.lang == "de" { "en" } else { "de" })[#c.switch-label]
    ]
  ]
]

#let footer(c) = el("footer", "foot")[
  #el("div", "wrap foot-inner")[
    #html.p[Romanesco]
    #el("div", "foot-links")[
      #html.a(href: if c.lang == "de" { "/de/datenschutz/" } else { "/privacy/" })[#c.footer.privacy]
      #html.a(href: if c.lang == "de" { "/de/impressum/" } else { "/imprint/" })[#c.footer.imprint]
      #html.a(href: c.other-home)[#c.switch-label]
    ]
  ]
]

#let render-privacy(c, other-href) = {
  show: tola-page.with(
    title: c.privacy.title + " · Romanesco",
    summary: c.privacy.description,
    head: page-head(c.privacy.title + " · Romanesco", c.privacy.description),
  )

  header(c, other-href)
  el("main", "legal-main")[
    #el("article", "wrap legal")[
      #html.p(class: "kicker")[#c.privacy.eyebrow]
      #html.h1[#c.privacy.title]
      #html.p(class: "lead legal-intro")[#c.privacy.intro]
      #for section in c.privacy.sections {
        el("section", "legal-section")[
          #html.h2[#section.title]
          #html.p[#section.body]
          #if "link" in section {
            html.p(class: "legal-source")[#html.a(href: section.link)[#section.link-label]]
          }
        ]
      }
      #html.p(class: "legal-updated")[#c.privacy.updated]
    ]
  ]
  footer(c)
}

#let render-imprint(c, other-href) = {
  show: tola-page.with(
    title: c.imprint.title + " · Romanesco",
    summary: c.imprint.description,
    head: page-head(c.imprint.title + " · Romanesco", c.imprint.description),
  )

  header(c, other-href)
  el("main", "legal-main")[
    #el("article", "wrap legal legal-short")[
      #html.p(class: "kicker")[#c.imprint.eyebrow]
      #html.h1[#c.imprint.title]
      #el("section", "legal-section")[
        #html.h2[#c.imprint.operator-title]
        #html.p[#c.imprint.operator]
        #html.p(class: "legal-todo")[#c.imprint.address-note]
      ]
      #el("section", "legal-section")[
        #html.h2[#c.imprint.contact-title]
        #html.p[#c.imprint.contact]
      ]
      #el("section", "legal-section")[
        #html.h2[#c.imprint.responsibility-title]
        #html.p[#c.imprint.responsibility]
      ]
    ]
  ]
  footer(c)
}
