import Foundation
final class FixtureTransport: ReviewTransport {
    var received: (([String: Any]) -> Void)?
    var disconnected: (() -> Void)?
    var initializationID = ""
    var sent: [[String: Any]] = []
    func start(path: String, initializationID: String) { self.initializationID = initializationID }
    func send(_ object: [String: Any]) { sent.append(object) }
    func stop() {}
}
let a = "11111111-1111-4111-8111-111111111111"
let b = "22222222-2222-4222-8222-222222222222"
let owner = "33333333-3333-4333-8333-333333333333"
var transports = [FixtureTransport]()
let bridge = ReviewBridge(makeTransport: { let t = FixtureTransport(); transports.append(t); return t })
func drain() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.04)) }
func connect(_ t: FixtureTransport) {
    t.received?(["type":"response", "method":"initialize", "requestId":t.initializationID,
                 "resultType":"success","result":["clientId":owner]])
    drain()
}
func change(_ t: FixtureTransport, _ thread: String, _ version: Int, _ change: [String: Any], host: String = "local",
            publisher: String = owner) {
    t.received?(["type":"broadcast","method":"thread-stream-state-changed","version":version,"sourceClientId":publisher,
                 "params":["hostId":host,"conversationId":thread,"change":change]])
    drain()
}
func pending(_ t: FixtureTransport, _ thread: String, _ method: String, version: Int = 13, revision: Int = 1) {
    change(t, thread, version, ["type":"snapshot","revision":revision,"conversationState":["requests":[
        ["method":method,"id":1,"params":["threadId":thread,"command":"printf fixture",
                                        "availableDecisions":["accept","decline"]]]
    ]]])
}
func requestsChanged(_ t: FixtureTransport, _ thread: String, from baseRevision: Int) {
    change(t, thread, 13, ["type":"patches","baseRevision":baseRevision,"revision":baseRevision + 1,
                           "patches":[["op":"replace","path":["requests"],"value":[]]]])
    precondition(t.sent.last?["method"] as? String == "thread-stream-following-changed")
    precondition((t.sent.last?["params"] as? [String: Any])?["following"] as? Bool == true)
}
func submitFixture(_ t: FixtureTransport, _ thread: String) {
    let review = bridge.reviews.first { $0.thread == thread }!
    precondition(review.response(decision: "acceptForSession") == nil)
    bridge.submit(review, decision: "accept")
    let call = t.sent.last!
    precondition(call["method"] as? String == "thread-follower-command-approval-decision")
    precondition(call["targetClientId"] as? String == owner)
    precondition((call["params"] as? [String: Any])?["requestId"] as? Int == 1)
    t.received?(["type":"response","requestId":call["requestId"]!,"resultType":"success","handledByClientId":owner])
    drain()
    precondition(bridge.successRevision == 1)
}
bridge.watch([a,b])
bridge.start(path: "fixture")
precondition(bridge.isEnabled && !bridge.isReady)
connect(transports[0])
precondition(bridge.isReady && transports[0].sent.count == 2)
let first = transports[0]
pending(first, a, "item/commandExecution/requestApproval", version: 99)
precondition(bridge.reviews.isEmpty)
change(first, a, 13, ["type":"snapshot","revision":1,"conversationState":["requests":[]]])
requestsChanged(first, a, from: 1)
precondition(bridge.isRefreshingRequests)
pending(first, a, "item/commandExecution/requestApproval", revision: 2)
precondition(!bridge.isRefreshingRequests)
pending(first, b, "fixture/unknown", version: 11)
precondition(Set(bridge.reviews.map(\.thread)) == Set([a,b]))
precondition(bridge.reviews.first(where: { $0.thread == b })?.response(decision:"accept") == nil)
submitFixture(first, a)
requestsChanged(first, a, from: 2)
change(first, a, 13, ["type":"snapshot","revision":3,"conversationState":["requests":[]]])
precondition(!bridge.isRefreshingRequests && bridge.reviews.map(\.thread) == [b])
transports[0].disconnected?()
drain()
precondition(!bridge.isReady && bridge.reviews.isEmpty)
bridge.start(path: "fixture")
connect(transports[1])
pending(transports[1],b,"item/commandExecution/requestApproval")
precondition(bridge.isReady && bridge.reviews.map(\.thread) == [b])
print("Passed v13 approval notification, explicit submission, clearance and reconnect, v11 compatibility, protocol allowlist, and independent threads.")

let second = transports[1]
let resumedOwner = "44444444-4444-4444-8444-444444444444"
func askForFollowers(thread: String, host: String = "local") {
    second.received?(["type":"broadcast","method":"thread-stream-following-status-requested",
                      "version":1,"sourceClientId":resumedOwner,
                      "params":["hostId":host,"conversationId":thread]])
    drain()
}
let beforeDiscovery = second.sent.count
askForFollowers(thread: a, host: "remote")
askForFollowers(thread: resumedOwner)
precondition(second.sent.count == beforeDiscovery)
change(second, a, 13, ["type":"snapshot","revision":20,"conversationState":["requests":[]]])
askForFollowers(thread: a)
precondition(second.sent.count == beforeDiscovery + 1)
precondition(second.sent.last?["method"] as? String == "thread-stream-following-changed")
precondition((second.sent.last?["params"] as? [String: Any])?["conversationId"] as? String == a)
let longCommand: [String: Any] = ["method":"item/commandExecution/requestApproval","id":7,
                                 "params":["threadId":a,"command":String(repeating:"printf fixture\n",count:200)]]
change(second, a, 13, ["type":"snapshot","revision":0,"conversationState":["requests":[longCommand]]],
       publisher:resumedOwner)
let recovered = bridge.reviews.first { $0.thread == a }
precondition(recovered?.owner == resumedOwner)
precondition(recovered?.response(decision:"accept") != nil)
change(second, a, 13, ["type":"snapshot","revision":2,"conversationState":["requests":[longCommand]]],
       publisher:resumedOwner)
change(second, a, 13, ["type":"snapshot","revision":1,"conversationState":["requests":[]]],
       publisher:resumedOwner)
precondition(bridge.reviews.first { $0.thread == a }?.request as? Int == 7)
change(second, a, 13, ["type":"snapshot","revision":3,"conversationState":["requests":[]]],
       publisher:resumedOwner)
let beforeDisconnect = second.sent.count
second.received?(["type":"broadcast","method":"client-status-changed",
                  "params":["status":"disconnected","clientId":resumedOwner]])
drain()
precondition(second.sent.count == beforeDisconnect + 1 && bridge.reviews.map(\.thread) == [b])
print("Passed follow rediscovery, owner revision restart, stale snapshot rejection, long-command routing, and recovery when an empty owner disconnects.")

func review(_ method: String, _ params: [String: Any]) -> LiveReview {
    LiveReview.decode(["method":method,"id":"fixture","params":params],thread:a,owner:owner)!
}
let command = review("item/commandExecution/requestApproval",
                     ["threadId":a,"command":String(repeating:"printf example\n",count:400)])
precondition(command.response(decision:"accept")?.0 == "thread-follower-command-approval-decision")
let filesystem = review("item/fileChange/requestApproval",["threadId":a,"itemId":"file-change"])
precondition(filesystem.response(decision:"accept")?.0 == "thread-follower-file-approval-decision")
let confirmation = review("mcpServer/elicitation/request",
    ["mode":"form","message":"Confirm this test operation","requestedSchema":["type":"object","properties":[:]]])
let yes = confirmation.response(decision:"accept")
precondition(yes?.0 == "thread-follower-submit-mcp-server-elicitation-response")
precondition(((yes?.1["response"] as? [String:Any])?["content"] as? [String:Any])?.isEmpty == true)
let form = review("mcpServer/elicitation/request",
    ["threadId":a,"mode":"openai/form","message":"Select test preferences",
     "requestedSchema":["type":"object","required":["theme","enabled"],
        "properties":["theme":["type":"string","enum":["light","dark"]],"enabled":["type":"boolean"]]]])
precondition(form.response(decision:"accept") == nil)
let answer = form.response(answers:["theme":"dark","enabled":"否"])
precondition(answer != nil)
let content = (answer?.1["response"] as? [String:Any])?["content"] as? [String:Any]
precondition(content?["enabled"] as? Bool == false && content?["theme"] as? String == "dark")
precondition(form.response(answers:["theme":"invalid","enabled":"是"]) == nil)
let sensitive = review("mcpServer/elicitation/request",
    ["threadId":a,"mode":"form","message":"Password",
     "requestedSchema":["type":"object","required":["password"],"properties":["password":["type":"string","format":"password"]]]])
precondition(sensitive.response(decision:"accept") == nil)
let verification = review("mcpServer/elicitation/request",["threadId":a,"mode":"openai/userVerification","message":"Verify"])
precondition(verification.response(decision:"accept") == nil)
precondition(LiveReview.decode(["method":"item/commandExecution/requestApproval","id":1,"params":["threadId":b,"command":"printf test"]],
                              thread:a,owner:owner) == nil)
let many = (0..<12).map { ["method":"item/commandExecution/requestApproval","id":$0,
                         "params":["threadId":a,"command":"printf fixture"]] as [String:Any] }
change(second,a,13,["type":"snapshot","revision":1,"conversationState":["requests":many]],publisher:resumedOwner)
precondition(bridge.reviews.filter { $0.thread == a }.count == 12)
print("Passed long command, file approval, thread-scoped MCP confirmation, simple forms, advanced-form fallback, cross-thread rejection and 12 pending requests.")

let asyncItem: [String:Any] = ["type":"agentMessage","id":"call_async_fixture","questions":[
    ["title":"Choose a test option","options":["One","Two"]]]]
let asyncTurn: [String:Any] = ["turnId":"active-async-turn","status":"inProgress","items":[asyncItem]]
func asyncSnapshot(_ turn: [String:Any], revision:Int) {
    change(second,a,13,["type":"snapshot","revision":revision,"conversationState":["requests":[],
        "turnHistory":["kind":"canonical","history":["entitiesByKey":["fixture":turn]]]]],publisher:resumedOwner)
}
asyncSnapshot(asyncTurn,revision:2)
let asyncReview = bridge.reviews.first { $0.method == "gptdragon/asyncQuestions" }!
let asyncKey = "[\"request_user_input_async\",\"call_async_fixture\",0]"
precondition(asyncReview.response(decision:"accept") == nil)
let asyncResponse = asyncReview.response(answers:[asyncKey:"One"])!
precondition(asyncResponse.0 == "thread-follower-steer-turn")
let asyncInput = asyncResponse.1["input"] as! [[String:Any]]
let replyText = asyncInput[0]["text"] as! String
precondition(replyText.contains("send_user_message_question_reply") && replyText.contains("questionItemId"))
let reply: [String:Any] = ["type":"steeringUserMessage","status":"accepted","input":asyncInput]
var answeredTurn = asyncTurn
answeredTurn["items"] = [asyncItem,reply]
asyncSnapshot(answeredTurn,revision:3)
precondition(bridge.reviews.filter { $0.thread == a }.isEmpty)
var rejectedTurn = asyncTurn
rejectedTurn["items"] = [asyncItem,["type":"steeringUserMessage","status":"rejected","input":asyncInput]]
asyncSnapshot(rejectedTurn,revision:4)
precondition(bridge.reviews.contains { $0.method == "gptdragon/asyncQuestions" })
var completedTurn = asyncTurn
completedTurn["status"] = "completed"
asyncSnapshot(completedTurn,revision:5)
precondition(!bridge.reviews.contains { $0.method == "gptdragon/asyncQuestions" })
change(second,a,13,["type":"patches","baseRevision":5,"revision":6,"patches":[
    ["op":"add","path":["turnHistory","history","entitiesByKey","fixture","items",0,"questions"],"value":[]]]],publisher:resumedOwner)
precondition(bridge.isRefreshingRequests)
asyncSnapshot(asyncTurn,revision:6)
precondition(bridge.reviews.contains { $0.method == "gptdragon/asyncQuestions" })
let alias="55555555-5555-4555-8555-555555555555"
bridge.watch([a,b],aliases:[a:alias])
change(second,a,13,["type":"snapshot","revision":7,"conversationState":["requests":[
    ["id":"alias-request","method":"item/commandExecution/requestApproval","params":["threadId":alias,"command":"printf fixture"]]]]],publisher:resumedOwner)
precondition(bridge.reviews.contains { $0.thread == a && $0.request as? String == "alias-request" })
let aliasCall=bridge.reviews.first { $0.request as? String == "alias-request" }!.response(decision:"accept")!
precondition(aliasCall.1["conversationId"] as? String == a)
precondition(LiveReview.decode(["id":1,"method":"item/fileChange/requestApproval","params":["threadId":b]],thread:a,owner:owner,requestThread:alias) == nil)
print("Passed canonical async question extraction, exact reply format, answered/rejected/completed handling, question patches, and explicit history-ID aliases with cross-chat isolation.")
