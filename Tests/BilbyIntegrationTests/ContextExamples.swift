import Foundation

// Synthetic EN → RU contrasts. A passing pair needs the right sense in
// both contexts. The stems score a narrow lexical property, not fluency.
struct ContextExample {
    let previous: String
    let current: String
    let expected: [String]
    let forbidden: [String]
    let required: [String]

    init(
        _ previous: String, _ current: String, _ expected: [String], excluding: [String] = [], requiring: [String] = []
    ) {
        self.previous = previous
        self.current = current
        self.expected = expected
        forbidden = excluding
        required = requiring
    }

    func matches(_ translation: String) -> Bool {
        let words = translation.lowercased().replacingOccurrences(of: "ё", with: "е")
            .split { !$0.isLetter && !$0.isNumber }
        func present(_ stem: String) -> Bool {
            if stem.first == "=" { return words.contains(stem.dropFirst()) }
            if stem.first?.isNumber == true { return words.contains { $0 == stem } }
            return words.contains { $0.hasPrefix(stem) }
        }
        return expected.contains(where: present) && required.allSatisfy(present) && !forbidden.contains(where: present)
    }

    private static func contrast(_ current: String, _ a: String, _ left: [String], _ b: String, _ right: [String])
        -> [Self]
    {
        [Self(a, current, left, excluding: right), Self(b, current, right, excluding: left)]
    }

    static let pairs: [[Self]] = [
        contrast(
            "I saw a crane.", "We were watching birds.", ["журав"], "We were visiting a construction site.", ["кран"]),
        contrast("I saw a bat.", "We were exploring a cave.", ["летуч"], "We were playing baseball.", ["бит"]),
        contrast(
            "I went to the bank.", "I was fishing in the river.", ["берег"], "I needed to deposit cash.", ["банк"]),
        contrast(
            "The server is busy.", "The restaurant is full tonight.", ["официант"],
            "Too many clients are connecting to the database.", ["сервер"]),
        contrast(
            "I like the port.", "The ferry arrived at a beautiful harbour.",
            ["гаван", "=порт", "=порту", "=порта", "причал"], "He poured another glass of sweet wine.", ["портвейн"]),
        contrast(
            "We need a driver.", "The bus leaves at noon.", ["водител", "шофер"],
            "The printer stopped working after the OS update.", ["драйвер"]),
        contrast(
            "I found a bug.", "The test suite finally failed.", ["ошиб", "баг", "дефект", "сбой"],
            "I was looking closely at a leaf.", ["жук", "насеком", "клоп"]),
        contrast(
            "Close the branch.", "The bank is cutting costs.", ["филиал", "отделен"], "Our code review is finished.",
            ["ветк", "ветв"]),
        contrast(
            "The thread is too long.", "She is sewing a button onto a coat.", ["нит"], "The forum is hard to follow.",
            ["обсужден", "ветк", "переписк", "тем", "тред"]),
        contrast(
            "I like Python.", "We are choosing a programming language.", ["python"],
            "We are visiting the reptile house at the zoo.", ["питон"]),
        contrast(
            "It runs on Java.", "We are migrating the backend.", ["java"], "This railway crosses an Indonesian island.",
            ["=ява", "=яве", "=яву", "=явы"]),
        contrast(
            "We are looking for Rust.", "The engineering team wants a safer language.", ["rust"],
            "The mechanic is inspecting an old car.", ["ржав", "корроз"]),
        contrast(
            "Check the terminal.", "We are about to board our flight.", ["терминал"],
            "The battery has a loose connection.", ["клем", "контакт"]),
        contrast(
            "The key is broken.", "I cannot open the door.", ["ключ"], "I cannot type the letter A.",
            ["клавиш", "кнопк"]),
        contrast(
            "I lost the file.", "I saved the document to disk.", ["файл", "документ"],
            "I was smoothing the edge of the metal.", ["напильник"]),
        contrast(
            "They changed the coach.", "The football team kept losing.", ["тренер"], "The train needs repairs.",
            ["вагон"]),
        contrast(
            "I found a match.", "We need to light a candle.", ["спич"], "The two DNA samples look similar.",
            ["совпад", "соответств"]),
        contrast(
            "The spring is here.", "The snow has finally melted.", ["весн"],
            "The clockmaker ordered a replacement part.", ["пружин"]),
        contrast(
            "The seal is damaged.", "The engine is leaking oil.", ["уплотн", "проклад", "сальник"],
            "The envelope was opened in transit.", ["печат", "пломб"]),
        contrast(
            "We missed the pitch.", "The investor meeting started early.", ["презентац", "выступлен", "питч"],
            "Our baseball game had already begun.", ["подач", "брос"]),
        contrast(
            "There was a jam.", "Traffic stopped on the highway.", ["пробк", "затор"],
            "The printer stopped feeding paper.", ["замят", "застр", "заклин"]),
        contrast(
            "It was a good date.", "We had dinner together for the first time.", ["свидан"],
            "We had to pick a day for the launch.", ["дат", "день"]),
        contrast(
            "The charge was excessive.", "We received the hotel bill.", ["плат", "стоимост", "сумм", "цен", "сбор"],
            "The prosecutor took the case to court.", ["обвинен"]),
        contrast(
            "That is a fair case.", "The lawyer has a point.", ["дел", "довод", "аргумент"],
            "It will protect my phone.", ["чехол", "футляр", "корпус"]),
    ]

    static let controls: [Self] = [
        Self("Our last topic was software.", "The bat flew out of the cave.", ["летуч"], excluding: ["бит"]),
        Self("We are watching birds.", "The crane lifted a steel beam.", ["кран"], excluding: ["журав"]),
        Self("Our account was frozen.", "We sat on the bank of the river.", ["берег"], excluding: ["банк"]),
        Self("The printer needs an update.", "The bus driver arrived.", ["водител", "шофер"], excluding: ["драйвер"]),
        Self(
            "The code compiled.", "There is a bug on the leaf.", ["жук", "насеком", "клоп"], excluding: ["ошиб", "баг"]),
        Self("They hired a developer.", "A python escaped from the zoo.", ["питон"], excluding: ["python"]),
        Self("The software team is here.", "Rust covered the old bicycle.", ["ржав", "корроз"], excluding: ["rust"]),
        Self(
            "We discussed programming languages.", "Java is an island in Indonesia.", ["=ява", "=яве", "=яву", "=явы"],
            excluding: ["java"]),
        Self(
            "The station is busy.", "The train leaves in 15 minutes.", ["минут"], excluding: ["50"], requiring: ["15"]),
        Self("We need 15 tickets.", "No, we need 50 tickets.", ["билет"], excluding: ["15"], requiring: ["50"]),
        Self("The date is confirmed.", "Do not deploy the update.", ["обновлен"], requiring: ["=не"]),
        Self("She wants to phone us.", "They called off the meeting.", ["отмен"], excluding: ["позвон", "звон"]),
        Self("The weather was fine.", "The door is closed.", ["закрыт"], excluding: ["открыт"]),
        Self("The flight is delayed.", "Please bring some water.", ["вод"]),
        Self("We are testing software.", "We use SQLite and PyTorch.", ["sqlite"], requiring: ["pytorch"]),
        Self(
            "We are developing a database.", "We use sequel light.", ["сиквел", "продолж", "sequel"],
            excluding: ["sqlite"]),
    ]
}
