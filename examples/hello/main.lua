-- 放到 Modules\<模组>\lua\main.lua，启动游戏后同一目录里会出现 hello.txt。
-- WSE2 找不到模块时 require 会结束进程，所以先查 preload。
if package.preload.hello then
    local hello = require("hello")
    local file = io.open("hello.txt", "w")
    file:write("2 + 3 = " .. hello.add(2, 3) .. "\n")
    file:close()
end
