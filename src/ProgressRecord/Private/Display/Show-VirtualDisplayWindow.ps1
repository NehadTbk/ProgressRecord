function Show-VirtualDisplayWindow {
    <#
    .SYNOPSIS
        Builds and runs the window. Runs inside the window's own runspace, started by Start-VirtualDisplay.

    .DESCRIPTION
        Two screens in one window: the overview with a row per PC, and the details of one
        PC after a click on its row. The click also sends SHOW with the name of the PC.
        Until a line about that PC comes in, the details only show what the row knows,
        without the buttons.

        Above the overview a green line tells which groups are done.

        While a rule counts down to turn a PC off, both screens have a button to keep it on.
        The window comes to the front when that starts, otherwise nobody would see it in time.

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
        # The last 60 speeds of every PC, so its graph is there right after the click
        $script:graphs = @{}
        # The rows of the overview, by the name of the PC
        $script:rows = [ordered]@{}
        # The PC on the detail screen, empty on the overview
        $script:shownPc = ''

        $font = [System.Drawing.Font]::new('Segoe UI', 10)
        $bigFont = [System.Drawing.Font]::new('Segoe UI', 20, [System.Drawing.FontStyle]::Bold)
        $boldFont = [System.Drawing.Font]::new('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)

        $form = [System.Windows.Forms.Form]::new()
        $form.Text = $Sync.Title
        $form.ClientSize = [System.Drawing.Size]::new(480, 430)
        $form.FormBorderStyle = 'FixedSingle'
        $form.MaximizeBox = $false
        $form.StartPosition = 'CenterScreen'
        $form.Font = $font

        # The top line stays on both screens
        $script:backButton = [System.Windows.Forms.Button]::new()
        $script:backButton.Location = [System.Drawing.Point]::new(12, 8)
        $script:backButton.Size = [System.Drawing.Size]::new(70, 28)
        $script:backButton.Text = 'Back'
        $script:backButton.Add_Click({ & $script:showScreen '' })
        $form.Controls.Add($script:backButton)

        $script:titleLabel = [System.Windows.Forms.Label]::new()
        $script:titleLabel.Font = $boldFont
        $script:titleLabel.Size = [System.Drawing.Size]::new(230, 26)
        $form.Controls.Add($script:titleLabel)

        $script:overviewPanel = [System.Windows.Forms.Panel]::new()
        $script:detailPanel = [System.Windows.Forms.Panel]::new()
        foreach ($panel in $script:overviewPanel, $script:detailPanel) {
            $panel.Location = [System.Drawing.Point]::new(0, 44)
            $panel.Size = [System.Drawing.Size]::new(480, 386)
            $form.Controls.Add($panel)
        }
        # More PCs than fit get a scroll bar
        $script:overviewPanel.AutoScroll = $true

        function Add-FormLabel([int]$X, [int]$Y, [int]$Width, $LabelFont, $Parent = $script:detailPanel) {
            $label = [System.Windows.Forms.Label]::new()
            $label.Location = [System.Drawing.Point]::new($X, $Y)
            $label.Size = [System.Drawing.Size]::new($Width, 26)
            if ($LabelFont) { $label.Font = $LabelFont }
            $Parent.Controls.Add($label)
            $label
        }

        $script:nameLabel = Add-FormLabel 12 10 300 $boldFont
        $script:statusLabel = Add-FormLabel 320 10 148 $boldFont
        $script:statusLabel.TextAlign = 'TopRight'
        $script:dryRunLabel = Add-FormLabel 320 12 148 $null $form
        $script:dryRunLabel.TextAlign = 'TopRight'
        $script:dryRunLabel.ForeColor = [System.Drawing.Color]::DarkRed
        $script:dryRunLabel.Text = 'DRY RUN'

        # Only there when a group is done, the rows then move down a little
        $script:readyLabel = Add-FormLabel 12 42 456 $boldFont $form
        $script:readyLabel.ForeColor = [System.Drawing.Color]::SeaGreen
        $script:readyLabel.AutoEllipsis = $true
        $script:showReady = {
            $show = $script:readyLabel.Text -ne ''
            $script:readyLabel.Visible = $show -and $script:shownPc -eq ''
            $top = if ($show) { 68 } else { 44 }
            if ($script:overviewPanel.Top -ne $top) { $script:overviewPanel.SetBounds(0, $top, 480, 430 - $top) }
        }

        # Everything on the PC counts in this speed, so it can be high while the download is paused
        $netCaption = Add-FormLabel 12 34 300 $null
        $netCaption.Height = 20
        $netCaption.ForeColor = [System.Drawing.Color]::DimGray
        $netCaption.Text = 'Network speed of this PC'
        $script:netLabel = Add-FormLabel 12 52 300 $bigFont
        $script:netLabel.Height = 36
        $script:peakLabel = Add-FormLabel 12 88 150 $null
        $script:diskLabel = Add-FormLabel 170 88 150 $null

        $script:downloadBar = [System.Windows.Forms.ProgressBar]::new()
        $script:downloadBar.Location = [System.Drawing.Point]::new(12, 114)
        $script:downloadBar.Size = [System.Drawing.Size]::new(300, 20)
        $script:detailPanel.Controls.Add($script:downloadBar)
        $script:downloadLabel = Add-FormLabel 320 114 148 $null

        $script:installBar = [System.Windows.Forms.ProgressBar]::new()
        $script:installBar.Location = [System.Drawing.Point]::new(12, 144)
        $script:installBar.Size = [System.Drawing.Size]::new(300, 20)
        $script:detailPanel.Controls.Add($script:installBar)
        $script:installLabel = Add-FormLabel 320 144 148 $null

        $script:etaLabel = Add-FormLabel 12 172 300 $null

        $script:graphBox = [System.Windows.Forms.PictureBox]::new()
        $script:graphBox.Location = [System.Drawing.Point]::new(12, 204)
        $script:graphBox.Size = [System.Drawing.Size]::new(300, 140)
        $script:graphBox.BorderStyle = 'FixedSingle'
        $script:graphBox.BackColor = [System.Drawing.Color]::White
        $script:graphBox.Add_Paint({
                param($control, $paintArgs)
                $values = @($script:graphs[$script:shownPc])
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
        $script:detailPanel.Controls.Add($script:graphBox)

        $script:pauseButton = [System.Windows.Forms.Button]::new()
        $script:pauseButton.Location = [System.Drawing.Point]::new(330, 204)
        $script:pauseButton.Size = [System.Drawing.Size]::new(138, 60)
        $script:pauseButton.Text = 'Pause'
        $script:pauseButton.Add_Click({
                $command = if ($script:pauseButton.Text -eq 'Resume') { 'RESUME' } else { 'PAUSE' }
                # With the id of the download on the screen, so the press can't reach another one
                $script:sync.Commands.Enqueue("$command $($script:shownId)")
            })
        $script:detailPanel.Controls.Add($script:pauseButton)

        $script:cancelButton = [System.Windows.Forms.Button]::new()
        $script:cancelButton.Location = [System.Drawing.Point]::new(330, 284)
        $script:cancelButton.Size = [System.Drawing.Size]::new(138, 60)
        $script:cancelButton.Text = 'Cancel'
        $script:cancelButton.Add_Click({ $script:sync.Commands.Enqueue("CANCEL $($script:shownId)") })
        $script:detailPanel.Controls.Add($script:cancelButton)

        # On the place of the buttons for a download, those are never there during a countdown
        $script:keepButton = [System.Windows.Forms.Button]::new()
        $script:keepButton.Location = [System.Drawing.Point]::new(330, 204)
        $script:keepButton.Size = [System.Drawing.Size]::new(138, 140)
        $script:keepButton.Text = 'Keep on'
        $script:keepButton.Font = $boldFont
        $script:keepButton.Visible = $false
        $script:keepButton.Add_Click({ $script:sync.Commands.Enqueue("KEEP $($script:shownPc)") })
        $script:detailPanel.Controls.Add($script:keepButton)
        $script:countingDown = $false

        # Under the graph, a warning of a rule can be a long text
        $script:noticeLabel = Add-FormLabel 12 352 456 $null
        $script:noticeLabel.ForeColor = [System.Drawing.Color]::Firebrick

        $script:form = $form
        $script:showView = {
            param($view)
            $script:shownId = $view.Id
            $script:nameLabel.Text = $view.Name
            $script:statusLabel.Text = $view.StatusText
            $script:statusLabel.ForeColor = [System.Drawing.Color]::FromName($view.StatusColor)
            $script:netLabel.Text = $view.NetText
            $script:peakLabel.Text = $view.PeakText
            $script:diskLabel.Text = $view.DiskText
            $script:downloadBar.Value = [math]::Max(0, $view.DownloadPercent)
            $script:downloadLabel.Text = $view.DownloadText
            $script:installBar.Value = [math]::Max(0, $view.InstallPercent)
            $script:installLabel.Text = $view.InstallText
            $script:etaLabel.Text = $view.EtaText
            $script:noticeLabel.Text = $view.NoticeText
            $script:pauseButton.Visible = $view.ShowPause -or $view.ShowResume
            $script:pauseButton.Text = if ($view.ShowResume) { 'Resume' } else { 'Pause' }
            $script:cancelButton.Visible = $view.ShowCancel
            $script:keepButton.Visible = $view.ShowKeepOn
            if ($view.ShowKeepOn) { $script:keepButton.BringToFront() }
        }

        # Goes to the details of a PC, or to the overview with an empty name
        $script:showScreen = {
            param([string]$Pc)
            $script:shownPc = $Pc
            $detail = $Pc -ne ''
            if ($detail) {
                # Start from an empty view: the id and the buttons on the screen can still be
                # the ones of the PC before this one
                $view = Get-VirtualDisplayView -Line ''
                $known = $script:rows[$Pc].Known
                foreach ($key in $known.Keys) { $view[$key] = $known[$key] }
                & $script:showView $view
                $script:graphBox.Invalidate()
            }
            $script:backButton.Visible = $detail
            $script:titleLabel.Location = [System.Drawing.Point]::new($(if ($detail) { 90 } else { 12 }), 12)
            $script:titleLabel.Text = if ($detail) { $Pc } else { 'All PCs' }
            $script:detailPanel.Visible = $detail
            $script:overviewPanel.Visible = -not $detail
            & $script:showReady
        }

        $script:addRow = {
            param([string]$Pc)
            $panel = [System.Windows.Forms.Panel]::new()
            $panel.Location = [System.Drawing.Point]::new(12, 8 + 84 * $script:rows.Count)
            $panel.Size = [System.Drawing.Size]::new(436, 76)
            $panel.BorderStyle = 'FixedSingle'
            $panel.BackColor = [System.Drawing.Color]::White
            $script:overviewPanel.Controls.Add($panel)

            $row = @{
                Name     = Add-FormLabel 8 6 260 $boldFont $panel
                Status   = Add-FormLabel 276 6 150 $null $panel
                Bar      = [System.Windows.Forms.ProgressBar]::new()
                Net      = Add-FormLabel 8 48 110 $null $panel
                Download = Add-FormLabel 118 48 160 $null $panel
                Eta      = Add-FormLabel 282 48 144 $null $panel
                Notice   = Add-FormLabel 8 48 418 $null $panel
                KeepOn   = [System.Windows.Forms.Button]::new()
            }
            $row.Notice.ForeColor = [System.Drawing.Color]::Firebrick
            $row.Notice.Visible = $false
            $row.Name.Text = $Pc
            $row.Status.TextAlign = 'TopRight'
            $row.Eta.TextAlign = 'TopRight'
            $row.Bar.Location = [System.Drawing.Point]::new(10, 34)
            $row.Bar.Size = [System.Drawing.Size]::new(414, 10)
            $panel.Controls.Add($row.Bar)

            # A click counts on the whole row, so also on the texts and the bar in it
            foreach ($control in @($panel) + @($panel.Controls)) {
                $control.Tag = $Pc
                $control.Cursor = [System.Windows.Forms.Cursors]::Hand
                $control.Add_Click({
                        $script:sync.Commands.Enqueue("SHOW $($this.Tag)")
                        & $script:showScreen $this.Tag
                    })
            }
            # After the loop: this button must not open the details
            $row.KeepOn.Location = [System.Drawing.Point]::new(330, 28)
            $row.KeepOn.Size = [System.Drawing.Size]::new(96, 40)
            $row.KeepOn.Text = 'Keep on'
            $row.KeepOn.Tag = $Pc
            $row.KeepOn.Visible = $false
            $row.KeepOn.Add_Click({ $script:sync.Commands.Enqueue("KEEP $($this.Tag)") })
            $panel.Controls.Add($row.KeepOn)
            $script:rows[$Pc] = $row
        }

        $script:showOverview = {
            param($computers)
            foreach ($computer in $computers) {
                if (-not $script:rows.Contains($computer.Name)) { & $script:addRow $computer.Name }
                $row = $script:rows[$computer.Name]
                $row.Known = @{} + $computer
                # The Name of a row is the PC, on the detail screen it's the download
                $row.Known.Remove('Name')
                $row.Status.Text = $computer.StatusText
                $row.Status.ForeColor = [System.Drawing.Color]::FromName($computer.StatusColor)
                $row.Bar.Value = [math]::Max(0, $computer.DownloadPercent)
                $row.Net.Text = $computer.NetText
                $row.Download.Text = $computer.DownloadText
                $row.Eta.Text = $computer.EtaText
                # There is only room for one of the two, and a warning is more important
                $row.Notice.Text = $computer.NoticeText
                $row.Notice.Visible = $computer.NoticeText -ne ''
                foreach ($label in $row.Net, $row.Download, $row.Eta) { $label.Visible = $computer.NoticeText -eq '' }
                $row.KeepOn.Visible = $computer.ShowKeepOn
                # Otherwise they lie over the button
                $row.Bar.Width = if ($computer.ShowKeepOn) { 312 } else { 414 }
                $row.Notice.Width = if ($computer.ShowKeepOn) { 316 } else { 418 }
            }
            $counting = @($computers | Where-Object { $_.ShowKeepOn }).Count -gt 0
            if ($counting -ne $script:countingDown) {
                $script:countingDown = $counting
                $script:form.TopMost = $counting
                if ($counting) {
                    if ($script:form.WindowState -eq 'Minimized') { $script:form.WindowState = 'Normal' }
                    $script:form.Activate()
                }
            }
        }

        $script:dryRunLabel.Visible = $false
        & $script:showScreen ''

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
                        # A line that can't be read changes nothing on the screen
                        if (-not $view.Valid) { continue }
                        foreach ($computer in $view.Computers) {
                            if (-not $script:graphs.Contains($computer.Name)) {
                                $script:graphs[$computer.Name] = [System.Collections.Generic.Queue[double]]::new()
                            }
                            $graph = $script:graphs[$computer.Name]
                            $graph.Enqueue($computer.NetMbps)
                            while ($graph.Count -gt 60) { [void]$graph.Dequeue() }
                        }
                        $newest = $view
                    }
                    if ($newest) {
                        $script:dryRunLabel.Visible = $newest.DryRun
                        $script:readyLabel.Text = $newest.ReadyText
                        & $script:showReady
                        & $script:showOverview $newest.Computers
                        if ($script:shownPc -and $newest.Pc -eq $script:shownPc) {
                            & $script:showView $newest
                            $script:graphBox.Invalidate()
                        }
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
