#let en-legal = (
  lang: "en",
  home: "/",
  other-home: "/de/",
  switch-label: "Deutsch",
  nav: (features: "Features", download: "Download", privacy: "Privacy"),
  footer: (privacy: "Privacy", imprint: "Imprint"),
  privacy: (
    title: "Privacy",
    description: "How the Romanesco website handles personal data.",
    eyebrow: "Privacy notice",
    intro: [Romanesco does not collect visitor data of its own. This static website has no analytics, advertising, tracking, accounts, contact forms, newsletters or externally hosted media. We do not set our own cookies.],
    sections: (
      (
        title: "Hosting on GitHub Pages",
        body: [This website is hosted by GitHub Pages, a service provided by GitHub, Inc. GitHub states that a visitor's IP address is logged and stored for security purposes whenever a GitHub Pages site is visited, whether or not the visitor is signed in. We do not add any further collection to that hosting.],
        link-label: "GitHub: What is GitHub Pages?",
        link: "https://docs.github.com/en/pages/getting-started-with-github-pages/what-is-github-pages#data-collection",
      ),
      (
        title: "GitHub's processing",
        body: [GitHub is responsible for the processing it performs to provide and secure GitHub Pages. Details about the information GitHub processes, its purposes and your rights are available in GitHub's privacy statement.],
        link-label: "GitHub General Privacy Statement",
        link: "https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement",
      ),
      (
        title: "The Romanesco app",
        body: [This website does not receive your recipes, meal plans, shopping lists or other app data. Romanesco stores app data on your device and, when you use sharing or synchronization, in your own iCloud. Apple's terms and privacy information apply to iCloud processing.],
      ),
      (
        title: "Contact and your rights",
        body: [For questions about this website, or to exercise applicable rights such as access, correction, deletion, restriction, objection or a complaint to a data-protection authority, contact the website operator at #("akoller@gmail.com"). For data processed by GitHub, please also consult GitHub's privacy statement and contact information.],
      ),
    ),
    updated: "Last updated: 10 November 2026",
  ),
  imprint: (
    title: "Imprint",
    description: "Operator and contact details for the Romanesco website.",
    eyebrow: "Legal notice",
    operator-title: "Website operator",
    operator: [Alexander Koller],
    contact-title: "Contact",
    contact: [Email: #html.a(href: "mailto:akoller@gmail.com")[#("akoller@gmail.com")]],
    address-note: [Postal address: to be added before publication.],
    responsibility-title: "Responsible for the content",
    responsibility: [Alexander Koller],
  ),
)

#let de-legal = (
  lang: "de",
  home: "/de/",
  other-home: "/",
  switch-label: "English",
  nav: (features: "Funktionen", download: "Download", privacy: "Datenschutz"),
  footer: (privacy: "Datenschutz", imprint: "Impressum"),
  privacy: (
    title: "Datenschutz",
    description: "Wie die Romanesco-Website mit personenbezogenen Daten umgeht.",
    eyebrow: "Datenschutzerklärung",
    intro: [Romanesco erhebt selbst keine Besucherdaten. Diese statische Website nutzt keine Analyse-, Werbe- oder Trackingdienste, keine Konten, Kontaktformulare, Newsletter oder extern eingebetteten Medien. Wir setzen keine eigenen Cookies.],
    sections: (
      (
        title: "Hosting über GitHub Pages",
        body: [Diese Website wird über GitHub Pages bereitgestellt, einen Dienst von GitHub, Inc. GitHub gibt an, dass beim Besuch einer GitHub-Pages-Website die IP-Adresse unabhängig von einer Anmeldung zu Sicherheitszwecken protokolliert und gespeichert wird. Wir ergänzen dieses Hosting um keine weitere Datenerhebung.],
        link-label: "GitHub: What is GitHub Pages?",
        link: "https://docs.github.com/en/pages/getting-started-with-github-pages/what-is-github-pages#data-collection",
      ),
      (
        title: "Verarbeitung durch GitHub",
        body: [Für die Verarbeitung, die GitHub zur Bereitstellung und Absicherung von GitHub Pages vornimmt, ist GitHub verantwortlich. Einzelheiten zu verarbeiteten Informationen, Zwecken und Rechten stehen in der Datenschutzerklärung von GitHub.],
        link-label: "GitHub General Privacy Statement",
        link: "https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement",
      ),
      (
        title: "Die Romanesco-App",
        body: [Diese Website erhält keine Rezepte, Wochenpläne, Einkaufslisten oder sonstigen App-Daten. Romanesco speichert App-Daten auf deinem Gerät und bei Nutzung von Freigabe oder Synchronisierung in deiner eigenen iCloud. Für die Verarbeitung durch iCloud gelten die Bedingungen und Datenschutzhinweise von Apple.],
      ),
      (
        title: "Kontakt und deine Rechte",
        body: [Bei Fragen zu dieser Website oder zur Ausübung anwendbarer Rechte wie Auskunft, Berichtigung, Löschung, Einschränkung, Widerspruch oder Beschwerde bei einer Datenschutzaufsichtsbehörde erreichst du den Websitebetreiber unter #("akoller@gmail.com"). Für Daten, die GitHub verarbeitet, beachte bitte auch die Datenschutzerklärung und Kontaktdaten von GitHub.],
      ),
    ),
    updated: "Stand: 10. November 2026",
  ),
  imprint: (
    title: "Impressum",
    description: "Anbieter- und Kontaktdaten der Romanesco-Website.",
    eyebrow: "Anbieterkennzeichnung",
    operator-title: "Websitebetreiber",
    operator: [Alexander Koller],
    contact-title: "Kontakt",
    contact: [E-Mail: #html.a(href: "mailto:akoller@gmail.com")[#("akoller@gmail.com")]],
    address-note: [Ladungsfähige Anschrift: vor der Veröffentlichung ergänzen.],
    responsibility-title: "Verantwortlich für den Inhalt",
    responsibility: [Alexander Koller],
  ),
)
