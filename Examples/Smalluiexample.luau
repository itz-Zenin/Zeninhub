local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local CoreGui = game:GetService("CoreGui")

local Player = Players.LocalPlayer

local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "LoaderUpdate"
ScreenGui.ResetOnSpawn = false
ScreenGui.Parent = CoreGui

local Main = Instance.new("Frame")
Main.Size = UDim2.new(0, 320, 0, 155)
Main.Position = UDim2.new(0.5, -160, 0.5, -77)
Main.BackgroundColor3 = Color3.fromRGB(25, 20, 38)
Main.BorderSizePixel = 0
Main.Parent = ScreenGui

Instance.new("UICorner", Main).CornerRadius = UDim.new(0, 12)

local Stroke = Instance.new("UIStroke")
Stroke.Color = Color3.fromRGB(150, 90, 255)
Stroke.Thickness = 1.5
Stroke.Parent = Main

local Title = Instance.new("TextLabel")
Title.Size = UDim2.new(1, -20, 0, 30)
Title.Position = UDim2.new(0, 15, 0, 12)
Title.BackgroundTransparency = 1
Title.Text = "LOADER UPDATED!"
Title.TextColor3 = Color3.fromRGB(190, 145, 255)
Title.Font = Enum.Font.GothamBold
Title.TextSize = 18
Title.TextXAlignment = Enum.TextXAlignment.Left
Title.Parent = Main

local Description = Instance.new("TextLabel")
Description.Size = UDim2.new(1, -30, 0, 45)
Description.Position = UDim2.new(0, 15, 0, 48)
Description.BackgroundTransparency = 1
Description.Text = "Our loader has been changed!\nJoin our Discord to get the new loader."
Description.TextColor3 = Color3.fromRGB(235, 230, 245)
Description.Font = Enum.Font.Gotham
Description.TextSize = 12
Description.TextWrapped = true
Description.TextXAlignment = Enum.TextXAlignment.Left
Description.Parent = Main

local Button = Instance.new("TextButton")
Button.Size = UDim2.new(1, -30, 0, 32)
Button.Position = UDim2.new(0, 15, 0, 105)
Button.BackgroundColor3 = Color3.fromRGB(145, 85, 255)
Button.Text = "JOIN DISCORD"
Button.TextColor3 = Color3.fromRGB(255, 255, 255)
Button.Font = Enum.Font.GothamBold
Button.TextSize = 13
Button.AutoButtonColor = true
Button.Parent = Main

Instance.new("UICorner", Button).CornerRadius = UDim.new(0, 8)

Button.MouseButton1Click:Connect(function()
    if setclipboard then
        setclipboard("https://discord.gg/7z4YfBVDCU")
    end
end)

Main.Size = UDim2.new(0, 0, 0, 155)

TweenService:Create(Main, TweenInfo.new(0.4, Enum.EasingStyle.Back), {
    Size = UDim2.new(0, 320, 0, 155)
}):Play()
