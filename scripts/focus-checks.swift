let url = "chrome-extension://" + extensionID + "/page_popup.html"
precondition(validPromptURL(url))
precondition(validPromptURL(url + "?popupWindow=1"))
for bad in [url + ".fake", url.replacingOccurrences(of:"chrome-extension",with:"https"), url.replacingOccurrences(of:extensionID,with:"other"), url.replacingOccurrences(of:extensionID,with:"other@" + extensionID)] {
    precondition(!validPromptURL(bad))
}
for i in 0..<6 {
    let prefix = Array("123456".prefix(i)).map(String.init) + Array(repeating:"",count:6-i)
    precondition(validPrefix(prefix,code:"123456",index:i))
    precondition(!validPrefix(prefix,code:"123456",index:(i+1)%6))
}
precondition(!validPrefix(["9","","","","",""],code:"123456",index:1))
precondition(browserIdentifier(for:"Enable Password AutoFill for Chrome") == "com.google.Chrome")
precondition(browserIdentifier(for:"Enable Password AutoFill for Chrome Canary") == nil)
print("URL, browser and six-digit prefix checks passed")
