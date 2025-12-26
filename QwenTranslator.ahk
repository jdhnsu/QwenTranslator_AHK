/*
================================================================================
脚本名称: QwenTranslator.ahk (Qwen AI 翻译助手)
作者: AutoHotkey Assistant
版本: 1.0
环境: AutoHotkey v2.0+
描述: 
    集成阿里云 Qwen (通义千问) API 实现中英文双向翻译。
    监听用户输入 "[翻译]内容" 并自动触发翻译，结果通过 GUI 显示。
    
配置说明:
    请在脚本下方的 CONFIGURATION 区域填入您的 DashScope API Key。
    获取地址: https://bailian.console.aliyun.com/
================================================================================
*/

#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent

; ==============================================================================
; CONFIGURATION (配置区域)
; ==============================================================================
global API_KEY := ""
global MODEL_NAME := "qwen-turbo"
global API_URL := "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions"
global LOG_ENABLED := true ; 是否启用日志记录
global LOG_DIR := A_ScriptDir . "\logs" ; 日志目录

; 加载配置文件
LoadConfig()

LoadConfig() {
    global API_KEY, MODEL_NAME
    configFile := A_ScriptDir . "\config.ini"
    
    if FileExist(configFile) {
        try {
            API_KEY := IniRead(configFile, "General", "api_key", "")
            MODEL_NAME := IniRead(configFile, "General", "model_name", "qwen-turbo")
        }
    }
    
    ; 如果没有 Key 或 Key 是默认值，提示用户输入
    if (API_KEY == "" || API_KEY == "sk-YOUR_API_KEY_HERE") {
        ib := InputBox("未检测到有效的 API Key。`n请在此输入您的 DashScope API Key:", "配置 Qwen 翻译助手", "w400 h130")
        if (ib.Result == "OK" && StrLen(ib.Value) > 10) {
            API_KEY := ib.Value
            ; 保存到配置文件
            IniWrite(API_KEY, configFile, "General", "api_key")
            MsgBox("API Key 已保存到 config.ini", "配置成功")
        } else {
            MsgBox("未配置 API Key，脚本将无法正常工作。", "警告", "Icon!")
        }
    }
}

; 界面设置
global GUI_FONT_SIZE := 11
global GUI_FONT_NAME := "Microsoft YaHei"

; ==============================================================================
; MAIN LOGIC (主逻辑)
; ==============================================================================

; 启动全局 InputHook 监听用户输入
; 用于捕获 "[翻译]" 和 "/ai" 等触发词 (兼容中文输入法)
global MainHook := InputHook("V")
MainHook.KeyOpt("{All}", "N") ; 监听所有按键通知
MainHook.OnChar := OnGlobalChar
MainHook.OnKeyDown := OnGlobalKeyDown ; 监听 Backspace
MainHook.Start()

; 用于存储最近输入的字符，以便进行模式匹配
global InputBuffer := ""
global MaxBufferLen := 20 ; 只需保留最近的20个字符足够检测触发词
global DebugMode := false ; 设置为 true 可在屏幕左上角显示当前捕获的按键流
global TriggerLock := false ; 防止重复触发的锁
global LastTriggerTime := 0 ; 上次触发时间戳

OnGlobalKeyDown(ih, vk, sc) {
    global InputBuffer, TriggerLock
    
    ; 检查 Backspace (VK_BACK = 0x08)
    if (vk == 0x08) {
        ; 检查是否处于输入法组合状态 (IME Composing)
        ; 如果正在组合中，Backspace 只是在修改拼音，不应该影响 InputBuffer
        if (!IME_IsComposing()) {
            ; 只有在非组合状态下，Backspace 才是真的删除了字符
            if (StrLen(InputBuffer) > 0) {
                InputBuffer := SubStr(InputBuffer, 1, -1)
                
                if (DebugMode) {
                    ToolTip("Buffer (Del): " . InputBuffer, 0, 0, 2)
                }
            }
        }
    }
    
    ; 检查 Enter/Escape 键，重置缓冲区
    if (vk == 0x0D || vk == 0x1B) { ; VK_RETURN = 0x0D, VK_ESCAPE = 0x1B
        InputBuffer := ""
        TriggerLock := false
    }
}

OnGlobalChar(ih, char) {
    global InputBuffer, TriggerLock, LastTriggerTime
    
    ; 如果正在触发中，跳过
    if (TriggerLock)
        return
    
    ; 过滤控制字符 (如 Backspace 本身可能产生的 Chr(8))
    if (Ord(char) < 32)
        return
    
    ; 过滤输入法组合状态中的字符
    if (IME_IsComposing())
        return
        
    ; 追加新字符
    InputBuffer .= char
    
    ; 保持缓冲区长度在限制范围内
    if (StrLen(InputBuffer) > MaxBufferLen) {
        InputBuffer := SubStr(InputBuffer, -MaxBufferLen)
    }
    
    ; 调试显示 (方便排查是否捕获到了正确的字符)
    if (DebugMode) {
        ToolTip("Buffer: [" . InputBuffer . "]", 0, 0, 2) ; ID 2 避免覆盖其他 ToolTip
    }
    
    ; 检查是否匹配触发词
    ; 使用 SetTimer 异步触发，避免阻塞 InputHook 的回调线程
    
    ; 防抖检测：距离上次触发至少间隔 500ms
    currentTime := A_TickCount
    if (currentTime - LastTriggerTime < 500)
        return
    
    bufferLen := StrLen(InputBuffer)
    
    ; 1. 检测 "/fy" (支持大小写)
    if (bufferLen >= 3) {
        lastThree := SubStr(InputBuffer, -3)
        if (lastThree = "/fy" || lastThree = "/FY" || lastThree = "/Fy") {
            TriggerLock := true
            LastTriggerTime := currentTime
            InputBuffer := "" ; 重置以防重复
            SetTimer(TriggerTranslateMode, -1) ; 负数表示只运行一次，立即执行
            return
        }
        
        ; 2. 检测 "/ai" (支持大小写)
        if (lastThree = "/ai" || lastThree = "/AI" || lastThree = "/Ai") {
            TriggerLock := true
            LastTriggerTime := currentTime
            InputBuffer := ""
            SetTimer(TriggerAIMode, -1)
            return
        }
    }
}

TriggerTranslateMode() {
    ; 暂停主钩子，避免在输入翻译内容时触发其他东西
    global MainHook, TriggerLock, InputBuffer
    MainHook.Stop()
    
    ; 短暂延迟确保键盘状态稳定
    Sleep(50)
    
    ; 提示用户开始输入
    ToolTip("正在监听翻译内容... (输入 EEND 结束)")
    
    ; 启动一个新的 InputHook 来捕获具体的翻译内容
    ih := InputHook("V") 
    ih.KeyOpt("{All}", "N")
    ih.OnChar := OnTranslateInputChar
    ih.Start()
    ih.Wait() 
    
    ToolTip() ; 清除提示
    
    fullText := ih.Input
    
    ; 重置状态并重启主钩子
    InputBuffer := ""
    TriggerLock := false
    MainHook.Start()
    
    ; 移除结尾的 EEND (支持各种大小写组合)
    endPattern := SubStr(fullText, -4)
    if (StrLower(endPattern) = "eend") {
        translateText := SubStr(fullText, 1, StrLen(fullText) - 4)
    } else {
        translateText := fullText
    }
    
    if (StrLen(Trim(translateText)) == 0)
        return
        
    ; 删除屏幕上的 "/fy" + 翻译内容 + "EEND"
    backspaceCount := StrLen(fullText) + 3 
    Send("{Backspace " . backspaceCount . "}")
    
    DoTranslate(translateText)
}

OnTranslateInputChar(ih, char) {
    ; 检查当前累积的输入是否以 EEND 结尾 (支持各种大小写)
    endPattern := SubStr(ih.Input, -4)
    if (StrLower(endPattern) = "eend") {
        ih.Stop()
    }
}

TriggerAIMode() {
    global MainHook, TriggerLock, InputBuffer
    MainHook.Stop()
    
    ; 短暂延迟确保键盘状态稳定
    Sleep(50)

    ToolTip("正在监听 AI 提问... (输入 END 结束)")
    
    ; 启动 InputHook 捕获 AI 提问
    ih := InputHook("V")
    ih.KeyOpt("{All}", "N")
    ih.OnChar := OnAIInputChar
    ih.Start()
    ih.Wait()
    
    ToolTip()
    
    fullText := ih.Input
    
    ; 重置状态并重启主钩子
    InputBuffer := ""
    TriggerLock := false
    MainHook.Start()
    
    ; 移除结尾的 END (支持各种大小写组合)
    endPattern := SubStr(fullText, -3)
    if (StrLower(endPattern) = "end") {
        questionText := SubStr(fullText, 1, StrLen(fullText) - 3)
    } else {
        questionText := fullText
    }
    
    if (StrLen(Trim(questionText)) == 0)
        return

    
    ; 删除屏幕上的 "/ai" + 问题 + "END"
    backspaceCount := StrLen(fullText) + 3 
    Send("{Backspace " . backspaceCount . "}")
    
    DoAskAI(questionText)
}

OnAIInputChar(ih, char) {
    ; 检查当前累积的输入是否以 END 结尾 (支持各种大小写)
    endPattern := SubStr(ih.Input, -3)
    if (StrLower(endPattern) = "end") {
        ih.Stop()
    }
}

; 备用热键: Ctrl+Alt+T 呼出输入框 (防止无法通过打字触发的情况)
^!t::
{
    ib := InputBox("请输入要翻译的文本:", "Qwen AI 翻译", "w400 h120")
    if (ib.Result == "OK" && StrLen(ib.Value) > 0) {
        DoTranslate(ib.Value)
    }
}

; 剪贴板 AI 处理: Ctrl+Alt+Y 将剪贴板内容发送给 翻译 处理
^!y::
{
    ; 获取剪贴板内容
    clipContent := A_Clipboard
    
    ; 检查剪贴板是否有有效内容
    if (StrLen(Trim(clipContent)) == 0) {
        ToolTip("剪贴板为空，请先复制内容")
        SetTimer(() => ToolTip(), -2000)
        return
    }
    
    ; 调用现有的 AI 问答函数
    DoTranslate(clipContent)
}

; ==============================================================================
; LOGGING FUNCTIONS (日志功能函数)
; ==============================================================================

WriteLog(logType, inputText, outputText := "", errorMsg := "") {
    global LOG_ENABLED, LOG_DIR
    
    if (!LOG_ENABLED)
        return
    
    ; 确保日志目录存在
    if (!DirExist(LOG_DIR)) {
        try {
            DirCreate(LOG_DIR)
        } catch {
            return ; 无法创建目录则跳过日志
        }
    }
    
    ; 生成日志文件名 (每天一个文件)
    logFile := LOG_DIR . "\" . FormatTime(, "yyyy-MM-dd") . ".log"
    
    ; 生成时间戳
    timestamp := FormatTime(, "yyyy-MM-dd HH:mm:ss")
    
    ; 构建日志内容
    logEntry := "============================================================`n"
    logEntry .= "[时间] " . timestamp . "`n"
    logEntry .= "[类型] " . logType . "`n"
    logEntry .= "[输入] " . inputText . "`n"
    
    if (errorMsg != "") {
        logEntry .= "[错误] " . errorMsg . "`n"
    } else if (outputText != "") {
        logEntry .= "[输出] " . outputText . "`n"
    }
    
    logEntry .= "`n"
    
    ; 写入文件 (追加模式)
    try {
        FileAppend(logEntry, logFile, "UTF-8")
    }
}

; ==============================================================================
; TRANSLATION FUNCTIONS (翻译功能函数)
; ==============================================================================

DoTranslate(text) {
    ToolTip("正在翻译中...")
    
    ; 记录请求日志
    WriteLog("翻译请求", text)
    
    ; 1. 构造请求数据
    prompt := "你是一个专业的中日文翻译助手。检测用户输入的语言：" 
            . "如果是中文，请直接翻译成日文；"
            . "如果是日文，请直接翻译成中文。"
            . "不需要任何解释、拼音或额外文本，只输出翻译结果。"
    
    messages := []
    messages.Push(Map("role", "system", "content", prompt))
    messages.Push(Map("role", "user", "content", text))
    
    payload := Map(
        "model", MODEL_NAME,
        "messages", messages,
        "temperature", 0.5
    )
    
    jsonPayload := JSON.Dump(payload)
    
    ; 2. 发送请求
    try {
        if (API_KEY == "" || API_KEY == "sk-YOUR_API_KEY_HERE") {
            throw Error("未配置有效的 API Key！请检查 config.ini")
        }

        response := SendHttpRequest(API_URL, jsonPayload)
        
        ; 3. 解析结果
        parsed := JSON.Load(response)
        
        if (parsed.Has("error")) {
            ToolTip("API 错误: " . parsed["error"]["message"])
            SetTimer(() => ToolTip(), -3000)
            return
        }
        
        if (parsed.Has("choices") && parsed["choices"].Length > 0) {
            translatedText := parsed["choices"][1]["message"]["content"]
            
            ; 记录成功结果
            WriteLog("翻译结果", text, translatedText)
            
            ; 4. 复制到剪贴板并模拟输入
            A_Clipboard := translatedText
            ToolTip("...")
            
            Sleep(500)
            SendInput("{Raw}" . translatedText)
            
            SetTimer(() => ToolTip(), -1000)
        } else {
            WriteLog("翻译失败", text, "", "未收到有效翻译结果")
            ToolTip("未收到有效翻译结果")
            SetTimer(() => ToolTip(), -3000)
        }
        
    } catch Error as err {
        WriteLog("翻译错误", text, "", err.Message)
        ToolTip("发生错误: " . err.Message)
        SetTimer(() => ToolTip(), -3000)
    }
}

DoAskAI(text) {
    ToolTip("正在思考中...")
    
    ; 记录请求日志
    WriteLog("AI提问", text)
    
    ; 1. 构造请求数据
    prompt := "你是一个智能助手。请简洁、准确地回答用户的问题。"
    
    messages := []
    messages.Push(Map("role", "system", "content", prompt))
    messages.Push(Map("role", "user", "content", text))
    
    payload := Map(
        "model", MODEL_NAME,
        "messages", messages,
        "temperature", 0.7
    )
    
    jsonPayload := JSON.Dump(payload)
    
    ; 2. 发送请求
    try {
        if (API_KEY == "" || API_KEY == "sk-YOUR_API_KEY_HERE") {
            throw Error("未配置有效的 API Key！请检查 config.ini")
        }

        response := SendHttpRequest(API_URL, jsonPayload)
        
        ; 3. 解析结果
        parsed := JSON.Load(response)
        
        if (parsed.Has("error")) {
            ToolTip("API 错误: " . parsed["error"]["message"])
            SetTimer(() => ToolTip(), -3000)
            return
        }
        
        if (parsed.Has("choices") && parsed["choices"].Length > 0) {
            aiResponse := parsed["choices"][1]["message"]["content"]
            
            ; 记录成功结果
            WriteLog("AI回答", text, aiResponse)
            
            ; 4. 复制到剪贴板并模拟输入
            A_Clipboard := aiResponse
            ToolTip("已复制到剪贴板，正在输入...")
            
            ; 模拟输入 (使用 SendInput 以支持较快速度，或 SendEvent 兼容性更好)
            ; 对于长文本，使用剪贴板粘贴通常更快且不易出错，
            ; 但用户要求 "模拟键盘人的输入"，这里我们用 SendInput 模拟打字效果
            ; 如果文本过长，建议还是用粘贴，或者分段发送
            
            Sleep(500) ; 稍微等待一下，给用户反应时间
            SendInput("{Raw}" . aiResponse)
            
            SetTimer(() => ToolTip(), -1000)
        } else {
            WriteLog("AI失败", text, "", "未收到有效回答")
            ToolTip("未收到有效回答")
            SetTimer(() => ToolTip(), -3000)
        }
        
    } catch Error as err {
        WriteLog("AI错误", text, "", err.Message)
        ToolTip("发生错误: " . err.Message)
        SetTimer(() => ToolTip(), -3000)
    }
}

SendHttpRequest(url, body) {
    ; 使用 WinHttp.WinHttpRequest.5.1
    req := ComObject("WinHttp.WinHttpRequest.5.1")
    
    ; 设置超时 (毫秒): Resolve, Connect, Send, Receive
    ; 要求响应在 3 秒左右，这里设置稍宽一点以防网络波动，但尽量快
    req.SetTimeouts(2000, 2000, 2000, 5000) 
    
    req.Open("POST", url, true) ; true = 异步模式? AHK中通常用同步简单，但为了不卡死界面...
    ; 注意: WinHttp 在 AHK 中如果用同步模式 (false) 会卡住脚本直到返回。
    ; 为了简单实现且代码清晰，这里使用同步模式，但配合 SetTimeouts 控制时间。
    ; 如果需要完全不卡界面，需要使用 Callback 或其他复杂手段。
    ; 这里改为同步模式以保证流程简单可靠。
    req.Open("POST", url, false) 
    
    req.SetRequestHeader("Content-Type", "application/json")
    req.SetRequestHeader("Authorization", "Bearer " . API_KEY)
    
    try {
        req.Send(body)
        req.WaitForResponse(5) ; 等待最多5秒
        
        ; 强制使用 UTF-8 解码 ResponseBody (解决乱码问题)
        ; WinHttp.ResponseText 默认可能使用系统编码 (如 GBK/CP1252) 导致 UTF-8 乱码
        arr := req.ResponseBody
        pData := NumGet(ComObjValue(arr) + 8 + A_PtrSize, "Ptr")
        length := arr.MaxIndex() + 1
        return StrGet(pData, length, "UTF-8")
        
    } catch as e {
        throw Error("网络请求失败 (代码 " . e.Number . "): " . e.Message)
    }
}

; ==============================================================================
; IME HELPER FUNCTIONS (输入法辅助函数)
; ==============================================================================

IME_IsComposing(hWnd := 0) {
    if !hWnd
        hWnd := WinExist("A") ; Active window
    
    ; 获取输入法上下文
    hIMC := DllCall("Imm32\ImmGetContext", "Ptr", hWnd, "Ptr")
    if !hIMC
        return false
        
    ; 检查 GCS_COMPSTR (0x0008) 长度
    ; 如果长度 > 0，说明正在输入拼音/组合中
    len := DllCall("Imm32\ImmGetCompositionString", "Ptr", hIMC, "UInt", 0x0008, "Ptr", 0, "UInt", 0)
    
    ; 释放上下文
    DllCall("Imm32\ImmReleaseContext", "Ptr", hWnd, "Ptr", hIMC)
    
    return (len > 0)
}

; ==============================================================================
; GUI FUNCTIONS (已弃用，保留为空或删除)
; ==============================================================================

ShowResultGUI(resultText, sourceText, isLoading := false) {
    ; 此函数已不再使用，功能已改为直接打字上屏
    return
}

; ==============================================================================
; JSON LIBRARY (内置简易 JSON 库，适配 AHK v2)
; ==============================================================================
class JSON {
    static Load(str) {
        if !str
            return Map()
        
        ; 简单的 JScript 桥接解析 (Win10/11 依然有效且稳定)
        ; 也可以使用正则解析，但 JScript 更处理转义字符更准确
        try {
            sc := ComObject("ScriptControl")
            sc.Language := "JScript"
            ; 定义一个 eval 函数
            sc.AddCode("function evalJSON(str){ return eval('(' + str + ')'); }")
            
            ; 获取对象
            jsObj := sc.Run("evalJSON", str)
            
            return this._ConvertJSToAHK(jsObj)
        } catch {
            ; 降级方案: 极简正则解析 (仅用于简单的 API 返回结构)
            ; 注意：生产环境建议使用更完整的 JSON 库，这里为了单文件便携性做简化处理
            return this._SimpleRegexParse(str)
        }
    }
    
    static Dump(obj) {
        if IsObject(obj) {
            if obj is Array {
                s := ""
                for index, value in obj
                    s .= "," . this.Dump(value)
                return "[" . SubStr(s, 2) . "]"
            } else if obj is Map {
                s := ""
                for key, value in obj
                    s .= "," . this.Dump(key) . ":" . this.Dump(value)
                return "{" . SubStr(s, 2) . "}"
            }
        }
        ; 修复: 纯数字 (Integer/Float) 不加引号
        if (Type(obj) == "Integer" || Type(obj) == "Float")
            return obj

        ; String escaping
        return '"' . StrReplace(StrReplace(StrReplace(String(obj), '\', '\\'), '"', '\"'), "`n", "\n") . '"'
    }

    static _ConvertJSToAHK(jsObj) {
        ; 递归将 COM 对象转换为 AHK Map/Array
        try {
            if (ComObjType(jsObj) == 9) ; Object/IDispatch
            {
                ; 尝试检测是数组还是对象
                isArr := false
                try {
                    if (jsObj.length >= 0)
                        isArr := true
                }
                
                if (isArr) {
                    arr := []
                    loop jsObj.length
                        arr.Push(this._ConvertJSToAHK(jsObj.%A_Index-1%))
                    return arr
                } else {
                    mp := Map()
                    ; 获取枚举器需要一些 hack，这里简化处理：
                    ; 由于 ScriptControl 在新系统兼容性问题，
                    ; 如果上述 Load 方法的 try 块失败，会自动走 RegexParse。
                    ; 如果成功，通常是简单的结构。
                    ; 真正的通用 COM 枚举比较复杂，此处为保持脚本简洁，
                    ; 建议用户确保系统支持 ScriptControl (32位/64位注册问题)
                    ; 或者主要依赖下面的 RegexParse
                    return "ComplexObject" 
                }
            }
        }
        return jsObj
    }
    
    ; 一个简易的正则解析器，用于不依赖 ScriptControl 的情况
    static _SimpleRegexParse(str) {
        ; 这是一个非常基础的解析器，主要用于提取 message.content
        ; 严谨项目请引入 thqby 的 JSON 库
        
        ; 尝试提取 content 内容 (针对 Qwen API 结构优化)
        if (RegExMatch(str, '"content":\s*"(.*?)(?<!\\)"', &match)) {
            ; 处理简单的转义
            content := match[1]
            content := StrReplace(content, '\"', '"')
            content := StrReplace(content, '\n', "`n")
            content := StrReplace(content, '\\', '\')
            
            return Map("choices", [Map("message", Map("content", content))])
        }
        
        ; 尝试提取 error message
        if (RegExMatch(str, '"message":\s*"(.*?)(?<!\\)"', &match)) {
             return Map("error", Map("message", match[1]))
        }
        
        return Map()
    }
}
