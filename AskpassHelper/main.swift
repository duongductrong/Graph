import Darwin
import Foundation

// Run by git (`GIT_ASKPASS`) and ssh (`SSH_ASKPASS`) with the question as the only argument. It passes the
// question to the running Graph and prints the answer. It holds and stores nothing.

let environment = ProcessInfo.processInfo.environment
guard CommandLine.arguments.count >= 2,
      let path = environment[AskpassWire.socketVariable],
      let token = environment[AskpassWire.tokenVariable],
      let operation = environment[AskpassWire.operationVariable] else { exit(1) }

let fd = AskpassWire.makeSocket()
guard fd >= 0, AskpassWire.withAddress(path, { connect(fd, $0, $1) }) == 0 else { exit(1) }

let request = AskpassWire.Request(token: token, operation: operation, prompt: CommandLine.arguments[1],
                                  kind: environment["SSH_ASKPASS_PROMPT"],
                                  directory: FileManager.default.currentDirectoryPath)
guard AskpassWire.writeLine(request, to: fd),
      let line = AskpassWire.readLine(from: fd),
      let answer = (try? JSONDecoder().decode(AskpassWire.Reply.self, from: line))?.answer else { exit(1) }
print(answer)
exit(0)
