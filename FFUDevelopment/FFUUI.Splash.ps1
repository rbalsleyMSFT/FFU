<#
.SYNOPSIS
    Provides a dark-first, zero-white-flash splash screen and Win32 dark-frame helper for FFU Builder UI.
.DESCRIPTION
    Supports two zero-dependency pure WPF splash styles:
    - Simple: Corporate-safe Windows 11 Fluent card with an original FFU flash-drive vector sweep animation.
    - Demoscene: Early-90s Amiga/PC demoscene tribute with 3D starfield, animated copper bars, sine-wave logo, and scroller.

    Can be dot-sourced by BuildFFUVM_UI.ps1 or invoked directly with -Preview to compare styles.
#>
[CmdletBinding()]
param(
    [switch]$Preview,
    [ValidateSet('Simple', 'Demoscene')]
    [string]$SplashStyle = 'Simple',
    [int]$PreviewSeconds = 5
)

function Resolve-FFUInitialThemeMode {
    [CmdletBinding()]
    param(
        [string]$FFUDevelopmentPath
    )

    # 1. Check saved FFUConfig.json first so explicit Dark/Light preference applies before first paint
    if (-not [string]::IsNullOrWhiteSpace($FFUDevelopmentPath)) {
        $configPath = Join-Path -Path $FFUDevelopmentPath -ChildPath 'config\FFUConfig.json'
        if (Test-Path -LiteralPath $configPath -PathType Leaf) {
            try {
                $cfg = Get-Content -LiteralPath $configPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                if ($null -ne $cfg -and $cfg.PSObject.Properties['ThemeMode']) {
                    $savedTheme = [string]$cfg.ThemeMode
                    if ($savedTheme -in @('Dark', 'Light')) {
                        return $savedTheme
                    }
                }
            }
            catch {
                # Ignore malformed config during pre-init; full config loader will handle it
            }
        }
    }

    # 2. Fall back to interactive Windows user's Dark/Light theme preference
    try {
        $prefs = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction Stop
        foreach ($propName in @('AppsUseLightTheme', 'SystemUsesLightTheme')) {
            $prop = $prefs.PSObject.Properties[$propName]
            if ($null -ne $prop -and $prop.Value -is [int]) {
                return $(if ($prop.Value -eq 0) { 'Dark' } else { 'Light' })
            }
        }
    }
    catch {
        # Fall through to default
    }

    return 'Dark'
}

function Set-FFUWindowPrePaintTheme {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Windows.Window]$Window,
        [ValidateSet('Dark', 'Light', 'System')]
        [string]$ThemeMode = 'Dark'
    )

    $useDark = ($ThemeMode -eq 'Dark')
    $surfaceHex = if ($useDark) { '#202020' } else { '#F3F3F3' }
    $Window.Background = ([System.Windows.Media.BrushConverter]::new()).ConvertFromString($surfaceHex)
    $Window.Opacity = 0

    if (-not ('FFU.DwmNativeMethods' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace FFU
{
    public static class DwmNativeMethods
    {
        [DllImport("dwmapi.dll", PreserveSig = true)]
        public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
    }
}
'@ -ErrorAction SilentlyContinue
    }

    $Window.Add_SourceInitialized({
        param($src, $evt)
        try {
            $helper = [System.Windows.Interop.WindowInteropHelper]::new($src)
            if ($helper.Handle -ne [IntPtr]::Zero -and ('FFU.DwmNativeMethods' -as [type])) {
                $darkVal = if ($src.Background -is [System.Windows.Media.SolidColorBrush] -and $src.Background.Color.R -lt 128) { 1 } else { 0 }
                # DWMWA_USE_IMMERSIVE_DARK_MODE = 20 (Windows 10 20H1+ / Windows 11)
                [void][FFU.DwmNativeMethods]::DwmSetWindowAttribute($helper.Handle, 20, [ref]$darkVal, 4)
            }
        }
        catch {
            # Non-fatal on older OS builds
        }
    })
}

function Show-FFUWindowSmoothFadeIn {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Windows.Window]$Window,
        [int]$DurationMs = 180
    )

    $anim = [System.Windows.Media.Animation.DoubleAnimation]::new(
        0.0,
        1.0,
        [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds($DurationMs))
    )
    $anim.EasingFunction = [System.Windows.Media.Animation.CubicEase]::new()
    $anim.EasingFunction.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
    $Window.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $anim)
}

function Start-FFUSplashScreen {
    [CmdletBinding()]
    param(
        [ValidateSet('Simple', 'Demoscene', 'None')]
        [string]$Style = 'Simple',
        [ValidateSet('Dark', 'Light')]
        [string]$ThemeMode = 'Dark',
        [string]$InitialStatus = 'Starting FFU Builder...',
        [int]$AutoCloseSeconds = 0
    )

    if ($Style -eq 'None') {
        return $null
    }

    $sync = [hashtable]::Synchronized(@{
        Style            = $Style
        ThemeMode        = $ThemeMode
        Status           = $InitialStatus
        AutoCloseSeconds = $AutoCloseSeconds
        CloseRequested   = $false
        Ready            = $false
        Error            = $null
    })

    $runspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $runspace.ApartmentState = [System.Threading.ApartmentState]::STA
    $runspace.ThreadOptions = [System.Management.Automation.Runspaces.PSThreadOptions]::ReuseThread
    $runspace.Open()
    $runspace.SessionStateProxy.SetVariable('sync', $sync)

    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $runspace

    [void]$ps.AddScript({
        try {
            Add-Type -AssemblyName PresentationCore, PresentationFramework, WindowsBase

            $isDark = ($sync.ThemeMode -eq 'Dark')
            $closing = $false

            if ($sync.Style -eq 'Simple') {
                $bgHex        = if ($isDark) { '#1E1E1E' } else { '#FAFAFA' }
                $borderHex    = if ($isDark) { '#383838' } else { '#D6D6D6' }
                $badgeBgHex   = if ($isDark) { '#14293F' } else { '#E6F2FB' }
                $titleHex     = if ($isDark) { '#FFFFFF' } else { '#1A1A1A' }
                $subHex       = if ($isDark) { '#A6A6A6' } else { '#5C5C5C' }
                $statusHex    = if ($isDark) { '#CCCCCC' } else { '#3B3B3B' }
                $trackHex     = if ($isDark) { '#333333' } else { '#E1E1E1' }
                $accentHex    = if ($isDark) { '#60CDFF' } else { '#0078D4' }
                $accentAltHex = if ($isDark) { '#0078D4' } else { '#005A9E' }

                $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        WindowStartupLocation="CenterScreen" ShowInTaskbar="False" Topmost="True"
        Width="470" Height="250" ResizeMode="NoResize" Opacity="0">
    <Border Margin="14" CornerRadius="12" Background="$bgHex" BorderBrush="$borderHex" BorderThickness="1">
        <Border.Effect>
            <DropShadowEffect BlurRadius="22" ShadowDepth="4" Opacity="0.45" Color="#000000"/>
        </Border.Effect>
        <Grid Margin="28,24,28,22">
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <!-- Header with original FFU flash-drive vector badge + animated flash sweep -->
            <StackPanel Grid.Row="0" Orientation="Horizontal" VerticalAlignment="Center">
                <Grid Width="54" Height="54" Margin="0,0,18,0">
                    <Border CornerRadius="12" Background="$badgeBgHex" BorderBrush="$accentAltHex" BorderThickness="1"/>
                    <!-- Original storage drive + flash bolt vector geometry -->
                    <Canvas Width="54" Height="54" ClipToBounds="True">
                        <!-- Drive body -->
                        <Path Data="M13,17 C13,14.8 14.8,13 17,13 L37,13 C39.2,13 41,14.8 41,17 L41,37 C41,39.2 39.2,41 37,41 L17,41 C14.8,41 13,39.2 13,37 Z"
                              Stroke="$accentHex" StrokeThickness="1.8" Fill="Transparent"/>
                        <!-- Flash bolt inside drive -->
                        <Path Data="M29,17 L21,28 L27,28 L25,37 L33,26 L27,26 Z" Fill="$accentHex"/>
                        <!-- Animated shimmer sweep across icon -->
                        <Rectangle x:Name="IconSweep" Width="18" Height="54" Canvas.Left="-22" Canvas.Top="0" Opacity="0.35">
                            <Rectangle.Fill>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                    <GradientStop Color="#00FFFFFF" Offset="0.0"/>
                                    <GradientStop Color="#FFFFFFFF" Offset="0.5"/>
                                    <GradientStop Color="#00FFFFFF" Offset="1.0"/>
                                </LinearGradientBrush>
                            </Rectangle.Fill>
                        </Rectangle>
                    </Canvas>
                </Grid>

                <StackPanel VerticalAlignment="Center">
                    <TextBlock Text="FFU Builder" FontFamily="Segoe UI Variable, Segoe UI" FontSize="24" FontWeight="SemiBold" Foreground="$titleHex"/>
                    <TextBlock Text="Full Flash Update Deployment Studio" FontFamily="Segoe UI Variable, Segoe UI" FontSize="12.5" Foreground="$subHex" Margin="0,2,0,0"/>
                </StackPanel>
            </StackPanel>

            <!-- Indeterminate Fluent accent bar -->
            <Border Grid.Row="2" Height="4" CornerRadius="2" Background="$trackHex" ClipToBounds="True" Margin="0,0,0,12">
                <Canvas Height="4">
                    <Border x:Name="ProgressPill" Width="125" Height="4" CornerRadius="2" Canvas.Left="-125">
                        <Border.Background>
                            <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                <GradientStop Color="$accentAltHex" Offset="0.0"/>
                                <GradientStop Color="$accentHex" Offset="0.5"/>
                                <GradientStop Color="$accentAltHex" Offset="1.0"/>
                            </LinearGradientBrush>
                        </Border.Background>
                    </Border>
                </Canvas>
            </Border>

            <!-- Live status caption -->
            <TextBlock x:Name="txtSplashStatus" Grid.Row="3" Text="Starting FFU Builder..."
                       FontFamily="Segoe UI Variable, Segoe UI" FontSize="12" Foreground="$statusHex"
                       TextTrimming="CharacterEllipsis"/>
        </Grid>
    </Border>
</Window>
"@
                $reader = [System.IO.StringReader]::new($xaml)
                $xmlReader = [System.Xml.XmlReader]::Create($reader)
                $win = [System.Windows.Markup.XamlReader]::Load($xmlReader)

                $txtStatus = $win.FindName('txtSplashStatus')
                $pill = $win.FindName('ProgressPill')
                $iconSweep = $win.FindName('IconSweep')

                $win.Add_Loaded({
                    # Smooth fade-in
                    $fadeIn = [System.Windows.Media.Animation.DoubleAnimation]::new(0.0, 1.0, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(160)))
                    $win.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fadeIn)

                    # Indeterminate Fluent progress sweep
                    $pillAnim = [System.Windows.Media.Animation.DoubleAnimation]::new(-125.0, 410.0, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(1350)))
                    $pillAnim.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
                    $ease = [System.Windows.Media.Animation.SineEase]::new()
                    $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseInOut
                    $pillAnim.EasingFunction = $ease
                    $pill.BeginAnimation([System.Windows.Controls.Canvas]::LeftProperty, $pillAnim)

                    # Subtle icon flash sweep
                    $sweepAnim = [System.Windows.Media.Animation.DoubleAnimation]::new(-22.0, 62.0, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(1750)))
                    $sweepAnim.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
                    $iconSweep.BeginAnimation([System.Windows.Controls.Canvas]::LeftProperty, $sweepAnim)

                    $sync.Ready = $true
                })

                $pollTimer = [System.Windows.Threading.DispatcherTimer]::new()
                $pollTimer.Interval = [TimeSpan]::FromMilliseconds(60)
                $pollTimer.Add_Tick({
                    if ($txtStatus.Text -ne $sync.Status) {
                        $txtStatus.Text = $sync.Status
                    }
                    if ($sync.CloseRequested -and -not $closing) {
                        $closing = $true
                        $pollTimer.Stop()
                        $fadeOut = [System.Windows.Media.Animation.DoubleAnimation]::new($win.Opacity, 0.0, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(160)))
                        $fadeOut.Add_Completed({ $win.Close() })
                        $win.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fadeOut)
                    }
                })
                $pollTimer.Start()
                [void]$win.ShowDialog()
            }
            else {
                # Early-90s Demoscene Tribute (pure WPF 60 FPS: 3D starfield + raster copper bars + sine-wave logo + marquee scroller)
                $xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        WindowStartupLocation="CenterScreen" ShowInTaskbar="False" Topmost="True"
        Width="560" Height="325" ResizeMode="NoResize" Opacity="0">
    <Border Margin="12" CornerRadius="8" Background="#070914" BorderBrush="#00E5FF" BorderThickness="1.5">
        <Border.Effect>
            <DropShadowEffect BlurRadius="24" ShadowDepth="0" Opacity="0.65" Color="#00A8E8"/>
        </Border.Effect>
        <Grid ClipToBounds="True">
            <!-- Animated scene canvas (stars + copper bars + sine logo + scroller) -->
            <Canvas x:Name="DemoCanvas" Width="534" Height="298" ClipToBounds="True" Background="#070914"/>

            <!-- Subtle CRT scanlines overlay -->
            <Rectangle IsHitTestVisible="False" Opacity="0.16">
                <Rectangle.Fill>
                    <DrawingBrush TileMode="Tile" Viewport="0,0,4,4" ViewportUnits="Absolute">
                        <DrawingBrush.Drawing>
                            <GeometryDrawing Brush="#000000">
                                <GeometryDrawing.Geometry>
                                    <RectangleGeometry Rect="0,2,4,2"/>
                                </GeometryDrawing.Geometry>
                            </GeometryDrawing>
                        </DrawingBrush.Drawing>
                    </DrawingBrush>
                </Rectangle.Fill>
            </Rectangle>

            <!-- Top retro header tag -->
            <DockPanel VerticalAlignment="Top" Margin="14,10,14,0">
                <TextBlock Text="[ 1991 // FULL FLASH UPDATE ENGINE ]" FontFamily="Consolas" FontSize="11" FontWeight="Bold" Foreground="#00E5FF"/>
                <TextBlock x:Name="txtFps" Text="60HZ PAL/VGA" FontFamily="Consolas" FontSize="11" Foreground="#FF4FD8" HorizontalAlignment="Right"/>
            </DockPanel>

            <!-- Bottom live status + segmented loader -->
            <StackPanel VerticalAlignment="Bottom" Margin="16,0,16,36">
                <TextBlock x:Name="txtSplashStatus" Text="INITIALIZING..." FontFamily="Consolas" FontSize="12" FontWeight="Bold" Foreground="#FFE66D" Margin="0,0,0,6"/>
                <Canvas x:Name="RetroBarCanvas" Height="10" Width="502" Background="#12182B"/>
            </StackPanel>

            <!-- Bottom scroller strip -->
            <Border VerticalAlignment="Bottom" Height="26" Background="#CC0C1124" BorderBrush="#263B6E" BorderThickness="0,1,0,0" ClipToBounds="True">
                <Canvas x:Name="ScrollerCanvas" Height="24" ClipToBounds="True">
                    <TextBlock x:Name="txtScroller"
                               Text="   *** FFU BUILDER ***   FULL FLASH UPDATE DEPLOYMENT STUDIO   *   ZERO WHITE FLASHBANG EDITION   *   PURE WPF 60FPS COPPER BARS + 3D STARFIELD   *   GREETZ TO RICHARD &amp; THE WINDOWS DEPLOYMENT CREW!   ***   "
                               FontFamily="Consolas" FontSize="13" FontWeight="Bold" Foreground="#00F5D4" Canvas.Top="4" Canvas.Left="540"/>
                </Canvas>
            </Border>
        </Grid>
    </Border>
</Window>
'@
                $reader = [System.IO.StringReader]::new($xaml)
                $xmlReader = [System.Xml.XmlReader]::Create($reader)
                $win = [System.Windows.Markup.XamlReader]::Load($xmlReader)

                $canvas = $win.FindName('DemoCanvas')
                $txtStatus = $win.FindName('txtSplashStatus')
                $retroBar = $win.FindName('RetroBarCanvas')
                $txtScroller = $win.FindName('txtScroller')

                $width = 534.0
                $height = 298.0
                $cx = $width / 2.0
                $cy = 128.0
                $rng = [System.Random]::new(1991)

                # 1. Create 3D starfield (60 stars)
                $stars = [System.Collections.Generic.List[pscustomobject]]::new()
                for ($i = 0; $i -lt 60; $i++) {
                    $ell = [System.Windows.Shapes.Ellipse]::new()
                    $ell.Fill = [System.Windows.Media.Brushes]::White
                    $ell.Width = 2
                    $ell.Height = 2
                    [void]$canvas.Children.Add($ell)
                    $stars.Add([pscustomobject]@{
                        Shape = $ell
                        X     = ($rng.NextDouble() * 2.0 - 1.0) * 260.0
                        Y     = ($rng.NextDouble() * 2.0 - 1.0) * 140.0
                        Z     = $rng.NextDouble() * 1.0 + 0.08
                    })
                }

                # 2. Create 5 classic raster/copper bars
                $barColors = @('#FF007F', '#00E5FF', '#7B2CBF', '#FFE66D', '#00B4D8')
                $copperBars = [System.Collections.Generic.List[pscustomobject]]::new()
                $bc = [System.Windows.Media.BrushConverter]::new()
                for ($b = 0; $b -lt $barColors.Count; $b++) {
                    $rect = [System.Windows.Shapes.Rectangle]::new()
                    $rect.Width = $width
                    $rect.Height = 20
                    $rect.Opacity = 0.42
                    $col = [System.Windows.Media.ColorConverter]::ConvertFromString($barColors[$b])
                    $grad = [System.Windows.Media.LinearGradientBrush]::new()
                    $grad.StartPoint = [System.Windows.Point]::new(0, 0)
                    $grad.EndPoint = [System.Windows.Point]::new(0, 1)
                    $grad.GradientStops.Add([System.Windows.Media.GradientStop]::new([System.Windows.Media.Color]::FromArgb(0, $col.R, $col.G, $col.B), 0.0))
                    $grad.GradientStops.Add([System.Windows.Media.GradientStop]::new($col, 0.5))
                    $grad.GradientStops.Add([System.Windows.Media.GradientStop]::new([System.Windows.Media.Color]::FromArgb(0, $col.R, $col.G, $col.B), 1.0))
                    $rect.Fill = $grad
                    [System.Windows.Controls.Canvas]::SetLeft($rect, 0)
                    [void]$canvas.Children.Add($rect)
                    $copperBars.Add([pscustomobject]@{ Rect = $rect; PhaseOffset = $b * 0.85 })
                }

                # 3. Create sine-wave bouncing "FFU BUILDER" characters
                $logoText = 'FFU BUILDER'
                $logoChars = [System.Collections.Generic.List[pscustomobject]]::new()
                $charSpacing = 34.0
                $startX = ($width - ($logoText.Length * $charSpacing)) / 2.0
                $logoPalette = @('#00F5D4', '#00BBF9', '#9B5DE5', '#F15BB5', '#FEE440')
                for ($c = 0; $c -lt $logoText.Length; $c++) {
                    $tb = [System.Windows.Controls.TextBlock]::new()
                    $tb.Text = $logoText[$c].ToString()
                    $tb.FontFamily = [System.Windows.Media.FontFamily]::new('Consolas')
                    $tb.FontSize = 42
                    $tb.FontWeight = [System.Windows.FontWeights]::ExtraBold
                    $tb.Foreground = $bc.ConvertFromString($logoPalette[$c % $logoPalette.Count])
                    $glow = [System.Windows.Media.Effects.DropShadowEffect]::new()
                    $glow.BlurRadius = 12
                    $glow.ShadowDepth = 2
                    $glow.Color = [System.Windows.Media.ColorConverter]::ConvertFromString('#00E5FF')
                    $tb.Effect = $glow
                    [System.Windows.Controls.Canvas]::SetLeft($tb, $startX + ($c * $charSpacing))
                    [System.Windows.Controls.Canvas]::SetTop($tb, 98.0)
                    [void]$canvas.Children.Add($tb)
                    $logoChars.Add([pscustomobject]@{ TextBlock = $tb; Index = $c })
                }

                # 4. Retro segmented loader blocks
                $segments = [System.Collections.Generic.List[System.Windows.Shapes.Rectangle]]::new()
                for ($s = 0; $s -lt 25; $s++) {
                    $seg = [System.Windows.Shapes.Rectangle]::new()
                    $seg.Width = 16
                    $seg.Height = 6
                    $seg.RadiusX = 1
                    $seg.RadiusY = 1
                    $seg.Fill = $bc.ConvertFromString('#1C2541')
                    [System.Windows.Controls.Canvas]::SetLeft($seg, 4 + ($s * 20))
                    [System.Windows.Controls.Canvas]::SetTop($seg, 2)
                    [void]$retroBar.Children.Add($seg)
                    $segments.Add($seg)
                }
                $segOnBrush = $bc.ConvertFromString('#00F5D4')
                $segBrightBrush = $bc.ConvertFromString('#FFE66D')
                $segOffBrush = $bc.ConvertFromString('#1C2541')

                $win.Add_Loaded({
                    $fadeIn = [System.Windows.Media.Animation.DoubleAnimation]::new(0.0, 1.0, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(160)))
                    $win.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fadeIn)
                    $sync.Ready = $true
                })
                $win.Add_MouseLeftButtonDown({ $sync.CloseRequested = $true })
                $win.Add_KeyDown({ param($s, $e) if ($e.Key -eq [System.Windows.Input.Key]::Escape) { $sync.CloseRequested = $true } })

                $startTimeUtc = [DateTime]::UtcNow
                $frame = 0
                $scrollX = 540.0
                $timer = [System.Windows.Threading.DispatcherTimer]::new()
                $timer.Interval = [TimeSpan]::FromMilliseconds(16)
                $timer.Add_Tick({
                    $script:frame++
                    if ($sync.AutoCloseSeconds -gt 0 -and ([DateTime]::UtcNow - $startTimeUtc).TotalSeconds -ge $sync.AutoCloseSeconds) {
                        $sync.CloseRequested = $true
                    }
                    $t = $script:frame * 0.065

                    # Update 3D stars
                    foreach ($st in $stars) {
                        $st.Z -= 0.018
                        if ($st.Z -le 0.05) {
                            $st.X = ($rng.NextDouble() * 2.0 - 1.0) * 260.0
                            $st.Y = ($rng.NextDouble() * 2.0 - 1.0) * 140.0
                            $st.Z = 1.0
                        }
                        $sx = $cx + ($st.X / $st.Z)
                        $sy = $cy + ($st.Y / $st.Z)
                        if ($sx -lt -10 -or $sx -gt ($width + 10) -or $sy -lt -10 -or $sy -gt ($height + 10)) {
                            $st.Z = 1.0
                            continue
                        }
                        $sz = [Math]::Max(1.2, (1.15 - $st.Z) * 3.6)
                        $st.Shape.Width = $sz
                        $st.Shape.Height = $sz
                        $st.Shape.Opacity = [Math]::Min(1.0, [Math]::Max(0.15, 1.1 - $st.Z))
                        [System.Windows.Controls.Canvas]::SetLeft($st.Shape, $sx)
                        [System.Windows.Controls.Canvas]::SetTop($st.Shape, $sy)
                    }

                    # Update copper bars
                    foreach ($bar in $copperBars) {
                        $by = 112.0 + ([Math]::Sin($t * 1.15 + $bar.PhaseOffset) * 58.0)
                        [System.Windows.Controls.Canvas]::SetTop($bar.Rect, $by)
                    }

                    # Update sine-wave logo
                    foreach ($ch in $logoChars) {
                        $ly = 92.0 + ([Math]::Sin($t * 1.8 + ($ch.Index * 0.55)) * 12.0)
                        [System.Windows.Controls.Canvas]::SetTop($ch.TextBlock, $ly)
                    }

                    # Update retro scanner bar
                    $activeIdx = [int](([Math]::Sin($t * 1.4) + 1.0) * 12.0)
                    for ($s = 0; $s -lt $segments.Count; $s++) {
                        $dist = [Math]::Abs($s - $activeIdx)
                        if ($dist -eq 0) { $segments[$s].Fill = $segBrightBrush }
                        elseif ($dist -le 2) { $segments[$s].Fill = $segOnBrush }
                        else { $segments[$s].Fill = $segOffBrush }
                    }

                    # Update horizontal scroller
                    $script:scrollX -= 2.1
                    if ($script:scrollX -lt -1520.0) { $script:scrollX = 540.0 }
                    [System.Windows.Controls.Canvas]::SetLeft($txtScroller, $script:scrollX)

                    # Sync status text
                    $upperStatus = ([string]$sync.Status).ToUpperInvariant()
                    if ($txtStatus.Text -ne $upperStatus) {
                        $txtStatus.Text = $upperStatus
                    }

                    if ($sync.CloseRequested -and -not $closing) {
                        $closing = $true
                        $timer.Stop()
                        $fadeOut = [System.Windows.Media.Animation.DoubleAnimation]::new($win.Opacity, 0.0, [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(180)))
                        $fadeOut.Add_Completed({ $win.Close() })
                        $win.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fadeOut)
                    }
                })
                $timer.Start()
                [void]$win.ShowDialog()
            }
        }
        catch {
            $sync.Error = $_.Exception.Message
        }
    })

    $asyncResult = $ps.BeginInvoke()

    return [PSCustomObject]@{
        Sync        = $sync
        PowerShell  = $ps
        Runspace    = $runspace
        AsyncResult = $asyncResult
    }
}

function Update-FFUSplashStatus {
    [CmdletBinding()]
    param(
        [psobject]$SplashHandle,
        [Parameter(Mandatory)]
        [string]$Status
    )

    if ($null -ne $SplashHandle -and $null -ne $SplashHandle.Sync) {
        $SplashHandle.Sync.Status = $Status
    }
}

function Stop-FFUSplashScreen {
    [CmdletBinding()]
    param(
        [psobject]$SplashHandle
    )

    if ($null -eq $SplashHandle) { return }
    try {
        if ($null -ne $SplashHandle.Sync) {
            $SplashHandle.Sync.CloseRequested = $true
        }
        if ($null -ne $SplashHandle.AsyncResult) {
            [void]$SplashHandle.AsyncResult.AsyncWaitHandle.WaitOne(1500)
        }
    }
    catch {
        # Non-fatal during shutdown
    }
    finally {
        try { if ($null -ne $SplashHandle.PowerShell) { $SplashHandle.PowerShell.Dispose() } } catch {}
        try { if ($null -ne $SplashHandle.Runspace) { $SplashHandle.Runspace.Close(); $SplashHandle.Runspace.Dispose() } } catch {}
    }
}

if ($Preview) {
    $theme = Resolve-FFUInitialThemeMode -FFUDevelopmentPath $PSScriptRoot
    $handle = Start-FFUSplashScreen -Style $SplashStyle -ThemeMode $theme -InitialStatus 'Previewing FFU Builder splash screen...'
    $stages = @(
        'Loading FFU.Common and FFUUI.Core modules...',
        'Preparing Fluent theme and interface...',
        'Checking Hyper-V and disk space...',
        'Loading saved configuration...',
        'Ready!'
    )
    $stepMs = [Math]::Max(300, [int](($PreviewSeconds * 1000) / $stages.Count))
    foreach ($stage in $stages) {
        Update-FFUSplashStatus -SplashHandle $handle -Status $stage
        Start-Sleep -Milliseconds $stepMs
    }
    Stop-FFUSplashScreen -SplashHandle $handle
}
