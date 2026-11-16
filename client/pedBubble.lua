local bubbles = {}
local pedToBubbleId = {}
local syncActive = false
local nextBubbleId = 0

local HEAD_BONE = 31086
local DEFAULT_SPEECH_PARAMS = 'SPEECH_PARAMS_FORCE_NORMAL_CLEAR'
local MAX_BUBBLE_DISTANCE = 35.0
local CLOSE_BUBBLE_DISTANCE = 4.0
local SCALE_AT_CLOSE = 1.05
local SCALE_AT_FAR = 0.42
local HEAD_Z_OFFSET = 0.20
local SCREEN_LEFT_OFFSET = 0.14

local BUBBLE_PRESETS = {
    default = { fill = '#ffffff', border = '#1a1a1a', text = '#141414' },
    soft = { fill = '#f8f9fb', border = '#3d4451', text = '#1f2430' },
    dark = { fill = '#25272c', border = '#5a6069', text = '#e8eaed' },
    success = { fill = '#ecfdf3', border = '#067647', text = '#054f31' },
    warning = { fill = '#fffaeb', border = '#b54708', text = '#7a2e0e' },
    danger = { fill = '#fef3f2', border = '#b42318', text = '#7a271a' },
    info = { fill = '#eff8ff', border = '#175cd3', text = '#1849a9' },
}

local function isHexColor(value)
    if type(value) ~= 'string' then return false end
    return value:match('^#[%x][%x][%x]$') ~= nil
        or value:match('^#[%x][%x][%x][%x][%x][%x]$') ~= nil
        or value:match('^#[%x][%x][%x][%x][%x][%x][%x][%x]$') ~= nil
end

local function normalizeBubbleStyle(style)
    style = style or {}
    local presetName = style.preset or 'default'
    local preset = BUBBLE_PRESETS[presetName] or BUBBLE_PRESETS.default

    return {
        preset = BUBBLE_PRESETS[presetName] and presetName or 'default',
        fill = isHexColor(style.fill) and style.fill or preset.fill,
        border = isHexColor(style.border) and style.border or preset.border,
        textColor = isHexColor(style.textColor) and style.textColor or preset.text,
    }
end

local function buildBubblePayload(data, x, y, scale)
    local style = data.style or normalizeBubbleStyle({})
    return {
        id = data.id,
        x = x,
        y = y,
        text = data.text,
        type = data.bubbleType,
        scale = scale,
        preset = style.preset or 'default',
        fill = style.fill,
        border = style.border,
        textColor = style.textColor,
    }
end

local function resolveShowArgs(ped, textOrOpts, durationMs, bubbleType, style)
    if type(textOrOpts) == 'table' then
        local opts = textOrOpts
        return {
            ped = ped,
            text = opts.text,
            durationMs = opts.durationMs or opts.duration,
            bubbleType = opts.type or opts.bubbleType or 'speech',
            style = normalizeBubbleStyle({
                preset = opts.preset,
                fill = opts.fill,
                border = opts.border,
                textColor = opts.textColor,
            }),
            speech = opts.speech,
            speechParams = opts.speechParams,
        }
    end

    return {
        ped = ped,
        text = textOrOpts,
        durationMs = durationMs,
        bubbleType = bubbleType,
        style = normalizeBubbleStyle(style or {}),
    }
end

local function newBubbleId(prefix)
    nextBubbleId = nextBubbleId + 1
    return ('%s-%s'):format(prefix or 'bubble', nextBubbleId)
end

local function getCameraHorizontalRight()
    local rot = GetGameplayCamRot(2)
    local rad = math.rad(rot.z)
    return vector3(-math.sin(rad), math.cos(rad), 0.0)
end

local function worldToScreen(x, y, z)
    local onScreen, sx, sy = GetScreenCoordFromWorldCoord(x, y, z)
    if onScreen and sx and sy then
        return true, sx, sy
    end

    local ok, screenX, screenY = World3dToScreen2d(x, y, z)
    if ok and screenX and screenY then
        return true, screenX, screenY
    end

    return false, nil, nil
end

local function getBubbleAnchor(ped)
    local head = GetPedBoneCoords(ped, HEAD_BONE, 0.0, 0.0, 0.0)
    local anchor = vector3(head.x, head.y, head.z + HEAD_Z_OFFSET)
    local camRight = getCameraHorizontalRight()
    return anchor - (camRight * SCREEN_LEFT_OFFSET)
end

local function getDistanceScale(dist)
    if not dist or dist <= CLOSE_BUBBLE_DISTANCE then
        return SCALE_AT_CLOSE
    end
    if dist >= MAX_BUBBLE_DISTANCE then
        return SCALE_AT_FAR
    end

    local t = (dist - CLOSE_BUBBLE_DISTANCE) / (MAX_BUBBLE_DISTANCE - CLOSE_BUBBLE_DISTANCE)
    return SCALE_AT_CLOSE + ((SCALE_AT_FAR - SCALE_AT_CLOSE) * t)
end

local function resolvePedBubbleScreen(ped)
    if not DoesEntityExist(ped) or not IsEntityOnScreen(ped) then
        return false, nil, nil, nil
    end

    local anchor = getBubbleAnchor(ped)
    local camCoords = GetGameplayCamCoord()
    local dist = #(camCoords - anchor)
    if dist > MAX_BUBBLE_DISTANCE then
        return false, nil, nil, nil
    end

    local onScreen, sx, sy = worldToScreen(anchor.x, anchor.y, anchor.z)
    if not onScreen then
        return false, nil, nil, nil
    end

    return true, sx, sy, getDistanceScale(dist)
end

local function playBubbleSpeech(ped, speech, speechParams)
    if not speech or not ped or not DoesEntityExist(ped) then return end
    pcall(function()
        exports[GetCurrentResourceName()]:PlaySpeech(ped, speech, speechParams or DEFAULT_SPEECH_PARAMS)
    end)
end

local function pushBubbleSync(payload)
    SendNUIMessage({
        action = 'syncPedBubbles',
        bubbles = payload or {},
    })
end

local function removeBubble(id)
    local data = bubbles[id]
    if not data then return end
    if data.ped and pedToBubbleId[data.ped] == id then
        pedToBubbleId[data.ped] = nil
    end
    bubbles[id] = nil
end

local function addBubble(opts)
    if not opts or not opts.text or opts.text == '' then return nil end

    local id = opts.id or newBubbleId(opts.ped and 'ped' or 'fixed')
    if opts.ped then
        local oldId = pedToBubbleId[opts.ped]
        if oldId then removeBubble(oldId) end
        pedToBubbleId[opts.ped] = id
    end

    bubbles[id] = {
        id = id,
        ped = opts.ped,
        fixedX = opts.fixedX,
        fixedY = opts.fixedY,
        text = opts.text,
        expires = GetGameTimer() + (opts.durationMs or 4000),
        bubbleType = opts.bubbleType == 'thought' and 'thought' or 'speech',
        style = normalizeBubbleStyle(opts.style),
    }

    if syncActive then return id end

    syncActive = true
    CreateThread(function()
        while next(bubbles) do
            local payload = {}
            local now = GetGameTimer()

            for id, data in pairs(bubbles) do
                if now >= data.expires then
                    removeBubble(id)
                elseif data.fixedX and data.fixedY then
                    payload[#payload + 1] = buildBubblePayload(data, data.fixedX, data.fixedY, 1.0)
                elseif data.ped and DoesEntityExist(data.ped) then
                    local onScreen, sx, sy, scale = resolvePedBubbleScreen(data.ped)
                    if onScreen then
                        payload[#payload + 1] = buildBubblePayload(data, sx, sy, scale)
                    end
                else
                    removeBubble(id)
                end
            end

            pushBubbleSync(payload)
            Wait(0)
        end

        pushBubbleSync({})
        syncActive = false
    end)

    return id
end

---@param ped number
---@param textOrOpts string|table Message text, or opts table { text, durationMs, type, preset, fill, border, textColor, speech?, speechParams? }
---@param durationMs number|nil
---@param bubbleType 'speech'|'thought'|nil
---@param style table|nil { preset?, fill?, border?, textColor? }
function ShowPedBubble(ped, textOrOpts, durationMs, bubbleType, style)
    local opts = resolveShowArgs(ped, textOrOpts, durationMs, bubbleType, style)
    if not opts.ped or not DoesEntityExist(opts.ped) or not opts.text or opts.text == '' then return end

    local resolvedType = opts.bubbleType == 'thought' and 'thought' or 'speech'
    addBubble({
        ped = opts.ped,
        text = opts.text,
        durationMs = opts.durationMs,
        bubbleType = resolvedType,
        style = opts.style,
    })

    if resolvedType == 'speech' and opts.speech then
        playBubbleSpeech(opts.ped, opts.speech, opts.speechParams)
    end
end

function ClearPedBubble(ped)
    local id = pedToBubbleId[ped]
    if id then removeBubble(id) end
end

function ClearAllPedBubbles()
    bubbles = {}
    pedToBubbleId = {}
    pushBubbleSync({})
end

exports('ShowPedBubble', ShowPedBubble)
exports('ClearPedBubble', ClearPedBubble)
exports('ClearAllPedBubbles', ClearAllPedBubbles)

local function parseBubbleArgs(args)
    local bubbleType = 'speech'
    local startIdx = 1
    if args[1] == 'thought' or args[1] == 'speech' then
        bubbleType = args[1]
        startIdx = 2
    end
    local text = table.concat(args, ' ', startIdx)
    if text == '' then
        text = bubbleType == 'thought' and 'Hmm...' or 'Test bubble!'
    end
    return bubbleType, text
end

RegisterCommand('testpedbubble', function(_, args)
    local bubbleType, text = parseBubbleArgs(args)
    ShowPedBubble(PlayerPedId(), text, 8000, bubbleType)
    lib.notify({
        title = 'Ped Bubble',
        description = ('%s bubble on your ped for 8s'):format(bubbleType),
        type = 'inform',
    })
end, false)

RegisterCommand('testpedbubblecolor', function(_, args)
    local preset = args[1] or 'success'
    if preset == 'speech' or preset == 'thought' then
        preset = 'success'
    end

    local text = table.concat(args, ' ', 2)
    if text == '' then
        text = 'Great find! 👍'
    end

    ShowPedBubble(PlayerPedId(), {
        text = text,
        durationMs = 8000,
        type = 'speech',
        preset = preset,
    })
    lib.notify({
        title = 'Ped Bubble',
        description = ('Preset "%s" bubble for 8s'):format(preset),
        type = 'inform',
    })
end, false)

RegisterCommand('testpedbubbleui', function()
    addBubble({
        id = 'ui-test',
        fixedX = 0.5,
        fixedY = 0.35,
        text = 'Welcome back! 👋',
        durationMs = 8000,
        bubbleType = 'speech',
        style = normalizeBubbleStyle({ preset = 'info' }),
    })
    lib.notify({
        title = 'Ped Bubble',
        description = 'Center screen UI test for 8s',
        type = 'inform',
    })
end, false)

RegisterCommand('clearpedbubble', function()
    ClearAllPedBubbles()
    lib.notify({
        title = 'Ped Bubble',
        description = 'Cleared all ped bubbles',
        type = 'inform',
    })
end, false)

TriggerEvent('chat:addSuggestion', '/testpedbubble', 'Test speech/thought bubble on your ped', {
    { name = 'type', help = 'speech or thought' },
    { name = 'message', help = 'bubble text (emoji ok)' },
})
TriggerEvent('chat:addSuggestion', '/testpedbubblecolor', 'Test colored ped bubble preset', {
    { name = 'preset', help = 'default, soft, dark, success, warning, danger, info' },
    { name = 'message', help = 'bubble text (emoji ok)' },
})
TriggerEvent('chat:addSuggestion', '/testpedbubbleui', 'Test ped bubble UI at screen center')
TriggerEvent('chat:addSuggestion', '/clearpedbubble', 'Clear all ped bubbles')

CreateThread(function()
    Wait(1000)
    pushBubbleSync({})
end)
