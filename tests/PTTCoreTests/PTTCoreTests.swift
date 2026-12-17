import Testing
@testable import PTTCore

@Test func promptTailKeepsEndAtWordBoundary() {
    #expect(promptTail("Vercel, Supabase, Orca", maxChars: 100) == "Vercel, Supabase, Orca")
    #expect(promptTail("Vercel, Supabase, Orca", maxChars: 12) == "Orca")
    #expect(promptTail("Vercel, Supabase, Orca", maxChars: 0) == "")
    #expect(promptTail("um dois três", maxChars: 9) == "dois três")
}
