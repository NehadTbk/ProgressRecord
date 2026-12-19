function Show-VirtualDisplayWindow {
    <#
    .SYNOPSIS
        Builds and runs the window. Runs inside the window's own runspace, started by Start-VirtualDisplay.

    .DESCRIPTION
        An error inside the window never shows the WinForms "unhandled exception" dialog:
        a normal error in the timer is kept in Sync.Error and the window keeps going, and
        an error that can't be handled (like Ctrl+C stopping PowerShell) ends the window
        cleanly. Either way Sync.Closed is set at the end, so the agent stops.

    .PARAMETER Sync
        The synchronized hashtable shared with the agent: the two queues and the flags.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Sync',
        Justification = 'Used by the event handlers of the window')]
    param($Sync)

    try {
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        [System.Windows.Forms.Application]::EnableVisualStyles()
        # An error in an event handler ends Application.Run and lands in the catch below,
        # instead of showing the WinForms error dialog
        [System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::ThrowException)

        $script:sync = $Sync
        $script:graph = [System.Collections.Generic.Queue[double]]::new()

        $font = [System.Drawing.Font]::new('Segoe UI', 10)
        $bigFont = [System.Drawing.Font]::new('Segoe UI', 20, [System.Drawing.FontStyle]::Bold)
        $boldFont = [System.Drawing.Font]::new('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)

        $form = [System.Windows.Forms.Form]::new()
        $form.Text = $Sync.Title
        $form.ClientSize = [System.Drawing.Size]::new(480, 360)
        $form.FormBorderStyle = 'FixedSingle'
        $form.MaximizeBox = $false
        $form.StartPosition = 'CenterScreen'
        $form.Font = $font

        function Add-FormLabel([int]$X, [int]$Y, [int]$Width, $LabelFont) {
            $label = [System.Windows.Forms.Label]::new()
            $label.Location = [System.Drawing.Point]::new($X, $Y)
            $label.Size = [System.Drawing.Size]::new($Width, 26)
            if ($LabelFont) { $label.Font = $LabelFont }
            $form.Controls.Add($label)
            $label
        }

        $script:nameLabel = Add-FormLabel 12 10 300 $boldFont
        $script:statusLabel = Add-FormLabel 320 10 148 $boldFont
        $script:statusLabel.TextAlign = 'TopRight'
        $script:dryRunLabel = Add-FormLabel 320 34 148 $null
        $script:dryRunLabel.TextAlign = 'TopRight'
        $script:dryRunLabel.ForeColor = [System.Drawing.Color]::DarkRed
        $script:dryRunLabel.Text = 'DRY RUN'

        $script:netLabel = Add-FormLabel 12 40 300 $bigFont
        $script:netLabel.Height = 40
        $script:peakLabel = Add-FormLabel 12 82 150 $null
        $script:diskLabel = Add-FormLabel 170 82 150 $null

        $script:downloadBar = [System.Windows.Forms.ProgressBar]::new()
        $script:downloadBar.Location = [System.Drawing.Point]::new(12, 114)
        $script:downloadBar.Size = [System.Drawing.Size]::new(300, 20)
        $form.Controls.Add($script:downloadBar)
        $script:downloadLabel = Add-FormLabel 320 114 148 $null

        $script:installBar = [System.Windows.Forms.ProgressBar]::new()
        $script:installBar.Location = [System.Drawing.Point]::new(12, 144)
        $script:installBar.Size = [System.Drawing.Size]::new(300, 20)
        $form.Controls.Add($script:installBar)
        $script:installLabel = Add-FormLabel 320 144 148 $null

        $script:etaLabel = Add-FormLabel 12 172 300 $null

        $script:graphBox = [System.Windows.Forms.PictureBox]::new()
        $script:graphBox.Location = [System.Drawing.Point]::new(12, 204)
        $script:graphBox.Size = [System.Drawing.Size]::new(300, 140)
        $script:graphBox.BorderStyle = 'FixedSingle'
        $script:graphBox.BackColor = [System.Drawing.Color]::White
        $script:graphBox.Add_Paint({
                param($control, $paintArgs)
                $values = @($script:graph)
                if ($values.Count -lt 2) { return }
                $width = $control.ClientSize.Width
                $height = $control.ClientSize.Height
                $max = [math]::Max(1.0, ($values | Measure-Object -Maximum).Maximum)
                $step = $width / 59.0
                $offset = 60 - $values.Count
                $points = for ($i = 0; $i -lt $values.Count; $i++) {
                    [System.Drawing.PointF]::new(($i + $offset) * $step, $height - 2 - ($values[$i] / $max) * ($height - 6))
                }
                $pen = [System.Drawing.Pen]::new([System.Drawing.Color]::SteelBlue, 2)
                $paintArgs.Graphics.SmoothingMode = 'AntiAlias'
                $paintArgs.Graphics.DrawLines($pen, [System.Drawing.PointF[]]$points)
                $pen.Dispose()
            })
        $form.Controls.Add($script:graphBox)

        $script:pauseButton = [System.Windows.Forms.Button]::new()
        $script:pauseButton.Location = [System.Drawing.Point]::new(330, 204)
        $script:pauseButton.Size = [System.Drawing.Size]::new(138, 60)
        $script:pauseButton.Text = 'Pause'
        $script:pauseButton.Add_Click({
                $command = if ($script:pauseButton.Text -eq 'Resume') { 'RESUME' } else { 'PAUSE' }
                # With the id of the download on the screen, so the press can't reach another one
                $script:sync.Commands.Enqueue("$command $($script:shownId)")
            })
        $form.Controls.Add($script:pauseButton)

        $script:cancelButton = [System.Windows.Forms.Button]::new()
        $script:cancelButton.Location = [System.Drawing.Point]::new(330, 284)
        $script:cancelButton.Size = [System.Drawing.Size]::new(138, 60)
        $script:cancelButton.Text = 'Cancel'
        $script:cancelButton.Add_Click({ $script:sync.Commands.Enqueue("CANCEL $($script:shownId)") })
        $form.Controls.Add($script:cancelButton)

        $script:form = $form
        $script:showView = {
            param($view)
            $script:shownId = $view.Id
            $script:nameLabel.Text = $view.Name
            $script:statusLabel.Text = $view.StatusText
            $script:dryRunLabel.Visible = $view.DryRun
            $script:netLabel.Text = $view.NetText
            $script:peakLabel.Text = $view.PeakText
            $script:diskLabel.Text = $view.DiskText
            $script:downloadBar.Value = [math]::Max(0, $view.DownloadPercent)
            $script:downloadLabel.Text = $view.DownloadText
            $script:installBar.Value = [math]::Max(0, $view.InstallPercent)
            $script:installLabel.Text = $view.InstallText
            $script:etaLabel.Text = $view.EtaText
            $script:pauseButton.Visible = $view.ShowPause -or $view.ShowResume
            $script:pauseButton.Text = if ($view.ShowResume) { 'Resume' } else { 'Pause' }
            $script:cancelButton.Visible = $view.ShowCancel
        }
        & $script:showView (Get-VirtualDisplayView -Line '')

        # Every 200 ms: take the new lines, show the newest, add each speed to the graph
        $timer = [System.Windows.Forms.Timer]::new()
        $timer.Interval = 200
        $timer.Add_Tick({
                if ($script:sync.CloseRequested) {
                    $script:form.Close()
                    return
                }
                try {
                    $line = $null
                    $newest = $null
                    while ($script:sync.Lines.TryDequeue([ref]$line)) {
                        $view = Get-VirtualDisplayView -Line $line
                        if ($view.Valid) {
                            $script:graph.Enqueue($view.NetMbps)
                            while ($script:graph.Count -gt 60) { [void]$script:graph.Dequeue() }
                        }
                        $newest = $view
                    }
                    if ($newest) {
                        & $script:showView $newest
                        $script:graphBox.Invalidate()
                    }
                }
                catch {
                    # Keep the window going, the agent logs the error when it closes the window
                    $script:sync.Error = $_.Exception.Message
                }
            })
        $timer.Start()

        $form.Add_FormClosed({ $script:sync.Closed = $true })
        [System.Windows.Forms.Application]::Run($form)
        $timer.Dispose()
    }
    catch {
        $Sync.Error = $_.Exception.Message
    }
    finally {
        $Sync.Closed = $true
    }
}
