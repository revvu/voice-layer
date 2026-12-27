import Testing
@testable import VoiceCore

@Suite struct MemoryTests {
    @Test func keepsTheLastSixExchangesInOrder() {
        var m = Memory()
        for i in 1...8 { m.add(.init(said: "q\(i)", reply: "a\(i)")) }
        #expect(m.exchanges.count == 6)
        #expect(m.exchanges.map(\.said) == ["q3", "q4", "q5", "q6", "q7", "q8"])
    }

    @Test func buildsMessagesWithSystemPromptFirstAndNewTurnLast() {
        var m = Memory()
        m.add(.init(said: "My name is Sam.", reply: "Nice to meet you, Sam."))
        let msgs = m.messages(system: "Be brief.", newTurn: "What is my name?")
        #expect(msgs == [
            ChatMessage(.system, "Be brief."),
            ChatMessage(.user, "My name is Sam."),
            ChatMessage(.assistant, "Nice to meet you, Sam."),
            ChatMessage(.user, "What is my name?"),
        ])
    }

    @Test func aTurnWithNoReplyJoinsTheNextSoRolesAlternate() {
        var m = Memory()
        m.add(.init(said: "Tell me a story.", reply: nil))
        let msgs = m.messages(system: "S", newTurn: "Actually, a joke.")
        #expect(msgs.map(\.role) == [.system, .user])
        #expect(msgs[1].content == "Tell me a story.\nActually, a joke.")
    }

    @Test func clearForgetsEverything() {
        var m = Memory()
        m.add(.init(said: "a", reply: "b"))
        m.clear()
        #expect(m.exchanges.isEmpty)
    }
}
