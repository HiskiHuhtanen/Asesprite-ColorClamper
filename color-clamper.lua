--[[
1. Get active sprite
        ↓
2. Get all pixels
        ↓
3. Build list of unique RGB colors
        ↓
4. Sort colors
    4.1 By RGB
    4.2 k-means
    4.3 weighted median
        ↓
5. Divide sorted colors into N equal segments
        ↓
6. Calculate average RGB of each segment
        ↓
7. Create color → replacement-color mapping
        ↓
8. Replace pixels --]]




-- ============================================================
-- COLOR HELPERS
-- ============================================================

--Conver RGB into a number
local function colorKey(color)
  return color.red * 65536 + color.green * 256 + color.blue
end

--Convert a number into RGB
local function colorFromKey(key)
  local red = math.floor(key / 65536)
  local green = math.floor(key / 256) % 256
  local blue = key % 256
  return red, green, blue
end


-- ============================================================
-- COLLECT COLORS
-- ============================================================

--Find every unique color
--Returns a sorted list
local function collectColors(sprite)
  print("[Color Clamper] Collecting colors...")
  local colors = {}
  local seen = {}

  --Go through layers
  local function collectFromLayers(layers)
    for _, layer in ipairs(layers) do
      if layer.isImage then
        for _, cel in ipairs(layer.cels) do
          for pixel in cel.image:pixels() do
            local pixelValue = pixel()
            local color = Color(pixelValue)

            if color and color.alpha > 0 then --Ignore transparency
              local key = colorKey(color)

              if not seen[key] then
                seen[key] = #colors + 1
                colors[#colors + 1] = {
                  key = key,
                  position = color.red + color.green + color.blue,
                  frequency = 1,
                }
              else
                colors[seen[key]].frequency = colors[seen[key]].frequency + 1
              end
            end
          end
        end
      elseif layer.isGroup then
        collectFromLayers(layer.layers)
      end
    end
  end

  collectFromLayers(sprite.layers)
  --Sort the colors
  table.sort(colors, function(left, right)
    if left.position == right.position then
      return left.key < right.key
    end
    return left.position < right.position
  end)
  print("[Color Clamper] Found " .. #colors .. " unique visible colors.")
  return colors
end


-- ============================================================
-- BUILD COLOR MAPPING
-- ============================================================

--Divide the sorted colors into N segments and calculate the average color of each segment
local function buildMapping(colors, segmentCount)
  print("[Color Clamper] Building " .. segmentCount .. " color groups...")
  local mapping = {}
  local colorCount = #colors

  for segment = 1, segmentCount do
    local first = math.floor((segment - 1) * colorCount / segmentCount) + 1
    local last = math.floor(segment * colorCount / segmentCount)

    if first <= last then
      local red, green, blue = 0, 0, 0
      for index = first, last do
        local r, g, b = colorFromKey(colors[index].key)
        red = red + r
        green = green + g
        blue = blue + b
      end

      local size = last - first + 1
      local average = Color{
        r = math.floor(red / size + 0.5),
        g = math.floor(green / size + 0.5),
        b = math.floor(blue / size + 0.5),
      }

      for index = first, last do
        mapping[colors[index].key] = average
      end
    end
  end

  print("[Color Clamper] Color mapping built.")
  return mapping
end

-- ============================================================
-- PERCEPTUAL COLOR MAPPING
-- ============================================================

--Convert sRGB into OKLab for perceptual color comparisons
local function rgbToOKLab(red, green, blue)
  local function linearize(value)
    value = value / 255
    if value <= 0.04045 then
      return value / 12.92
    end
    return ((value + 0.055) / 1.055) ^ 2.4
  end

  red = linearize(red)
  green = linearize(green)
  blue = linearize(blue)

  local l = 0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue
  local m = 0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue
  local s = 0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue

  local function cubeRoot(value)
    return value < 0 and -((-value) ^ (1 / 3)) or value ^ (1 / 3)
  end

  l = cubeRoot(l)
  m = cubeRoot(m)
  s = cubeRoot(s)

  return
    0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
end

--Convert OKLab back into RGB
local function okLabToRGB(lightness, greenRed, blueYellow)
  local l = lightness + 0.3963377774 * greenRed + 0.2158037573 * blueYellow
  local m = lightness - 0.1055613458 * greenRed - 0.0638541728 * blueYellow
  local s = lightness - 0.0894841775 * greenRed - 1.2914855480 * blueYellow

  l = l * l * l
  m = m * m * m
  s = s * s * s

  local red =  4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
  local green = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
  local blue = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s

  local function encode(value)
    value = math.max(0, math.min(1, value))
    if value <= 0.0031308 then
      return value * 12.92 * 255
    end
    return (1.055 * value ^ (1 / 2.4) - 0.055) * 255
  end

  return
    math.floor(encode(red) + 0.5),
    math.floor(encode(green) + 0.5),
    math.floor(encode(blue) + 0.5)
end

local function colorDistance(left, right)
  local lightness = left[1] - right[1]
  local greenRed = left[2] - right[2]
  local blueYellow = left[3] - right[3]
  return lightness * lightness + greenRed * greenRed + blueYellow * blueYellow
end

--Cluster colors by perceptual distance and map them to their cluster centers
local function buildPerceptualMapping(colors, segmentCount)
  print("[Color Clamper] Building " .. segmentCount .. " perceptual color groups...")
  local mapping = {}
  local colorCount = #colors
  local groupCount = math.min(segmentCount, colorCount)
  local values = {}
  local centers = {}

  for index, color in ipairs(colors) do
    local red, green, blue = colorFromKey(color.key)
    local lightness, greenRed, blueYellow = rgbToOKLab(red, green, blue)
    values[index] = {
      lightness,
      greenRed,
      blueYellow,
      frequency = color.frequency,
    }
  end

  --Start with the dominant color, then choose perceptually distant colors.
  local dominantIndex = 1
  for index = 2, colorCount do
    if values[index].frequency > values[dominantIndex].frequency then
      dominantIndex = index
    end
  end

  centers[1] = {
    values[dominantIndex][1],
    values[dominantIndex][2],
    values[dominantIndex][3],
  }

  local selected = {[dominantIndex] = true}
  for group = 2, groupCount do
    local bestIndex = nil
    local bestDistance = -1

    for index, value in ipairs(values) do
      if not selected[index] then
        local nearestDistance = colorDistance(value, centers[1])
        for existingGroup = 2, group - 1 do
          local distance = colorDistance(value, centers[existingGroup])
          if distance < nearestDistance then
            nearestDistance = distance
          end
        end

        if nearestDistance > bestDistance then
          bestIndex = index
          bestDistance = nearestDistance
        end
      end
    end

    selected[bestIndex] = true
    centers[group] = {
      values[bestIndex][1],
      values[bestIndex][2],
      values[bestIndex][3],
    }
  end

  local assignments = {}
  for iteration = 1, 10 do
    local totals = {}
    local counts = {}

    for group = 1, groupCount do
      totals[group] = {0, 0, 0}
      counts[group] = 0
    end

    for index, value in ipairs(values) do
      local nearestGroup = 1
      local nearestDistance = colorDistance(value, centers[1])

      for group = 2, groupCount do
        local distance = colorDistance(value, centers[group])
        if distance < nearestDistance then
          nearestGroup = group
          nearestDistance = distance
        end
      end

      assignments[index] = nearestGroup
      totals[nearestGroup][1] = totals[nearestGroup][1] + value[1] * value.frequency
      totals[nearestGroup][2] = totals[nearestGroup][2] + value[2] * value.frequency
      totals[nearestGroup][3] = totals[nearestGroup][3] + value[3] * value.frequency
      counts[nearestGroup] = counts[nearestGroup] + value.frequency
    end

    for group = 1, groupCount do
      if counts[group] > 0 then
        centers[group] = {
          totals[group][1] / counts[group],
          totals[group][2] / counts[group],
          totals[group][3] / counts[group],
        }
      end
    end
  end

  for index, color in ipairs(colors) do
    local center = centers[assignments[index]]
    local red, green, blue = okLabToRGB(center[1], center[2], center[3])
    mapping[color.key] = Color{r = red, g = green, b = blue}
  end

  print("[Color Clamper] Perceptual color mapping built.")
  return mapping
end

local function replacePixels(sprite, mapping)
  print("[Color Clamper] Replacing pixels...")
  local replaced = 0

  local function replaceInLayers(layers)
    for _, layer in ipairs(layers) do
      if layer.isImage then
        for _, cel in ipairs(layer.cels) do
          for pixel in cel.image:pixels() do
            local pixelValue = pixel()
            local color = Color(pixelValue)

            if color and color.alpha > 0 then
              local replacement = mapping[colorKey(color)]

              if replacement then
                pixel(replacement.rgbaPixel)
                replaced = replaced + 1
              end
            end
          end
        end
      elseif layer.isGroup then
        replaceInLayers(layer.layers)
      end
    end
  end

  replaceInLayers(sprite.layers)
  print("[Color Clamper] Replaced " .. replaced .. " pixels.")
end

local function clampColors(segmentCount, usePerceptualClustering)
  print("[Color Clamper] Starting clamp with " .. segmentCount .. " groups.")
  local sprite = app.activeSprite
  if not sprite then
    print("[Color Clamper] No active sprite.")
    app.alert("Open a sprite before running Color Clamper.")
    return
  end

  local colors = collectColors(sprite)
  if #colors == 0 then
    print("[Color Clamper] No visible pixels found.")
    app.alert("The active sprite has no visible pixels to clamp.")
    return
  end

  local mapping
  if usePerceptualClustering then
    mapping = buildPerceptualMapping(colors, segmentCount)
  else
    mapping = buildMapping(colors, segmentCount)
  end
  print("[Color Clamper] Applying changes...")
  app.transaction(function()
    replacePixels(sprite, mapping)
  end)
  print("[Color Clamper] Finished successfully.")
end

local function showClampDialog()
  print("[Color Clamper] Opening dialog.")
  local dialog = Dialog("Color Clamper")
  dialog:number{
    id = "segments",
    label = "Color groups:",
    text = "8",
    decimals = 0,
  }
  dialog:check{
    id = "perceptual",
    label = "Clustering:",
    text = "Use perceptual color clustering",
    selected = true,
  }
  dialog:button{
    id = "ok",
    text = "Clamp",
    focus = true,
    onclick = function()
      print("[Color Clamper] Clamp button pressed.")
      local segments = math.floor(dialog.data.segments)
      if segments < 1 then
        print("[Color Clamper] Invalid group count: " .. segments)
        app.alert("Color groups must be a positive whole number.")
        return
      end
      dialog:close()
      clampColors(segments, dialog.data.perceptual)
    end,
  }
  dialog:button{
    id = "cancel",
    text = "Cancel",
    onclick = function()
      print("[Color Clamper] Dialog cancelled.")
      dialog:close()
    end,
  }
  dialog:show{wait = false}
end

function init(plugin)
  print("[Color Clamper] Initializing extension.")
  plugin:newCommand{
    id = "color-clamper",
    title = "Clamp Colors...",
    group = "palette",
    onclick = showClampDialog,
  }
  print("[Color Clamper] Extension command registered.")
end

if not plugin then
  print("[Color Clamper] Running as a script.")
  showClampDialog()
end
