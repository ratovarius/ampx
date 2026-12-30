import CoreGraphics

/// Layout constants in logical points. Player values come from ReferenceMeasurementsV2 (2× source);
/// Equalizer/Playlist values remain unvalidated V1 until their reconstruction tasks.
enum AmpXMetrics {
    static let compositionWidth: CGFloat = 490
    static let playerHeight: CGFloat = 223.5
    static let equalizerHeight = playerHeight
    static let playlistHeight: CGFloat = 305
    static let entheaHeight: CGFloat = 290
    static let automixHeight: CGFloat = 255
    static let moduleGap: CGFloat = 6

    static let headerHeight: CGFloat = 28.5
    /// Row-area top (10) + footer gap (2) + footer (68.5); reference Playlist 305 pt with a 196 pt viewport.
    static let playlistNonRowChrome: CGFloat = 80.5
    static let playlistRowHeight: CGFloat = 22
    static let minimumPlaylistViewportHeight: CGFloat = playlistRowHeight * 3
    static let defaultPlaylistViewportHeight: CGFloat = playlistHeight - headerHeight - playlistNonRowChrome
    /// Spec Revision 9: the Playlist may be wider than the reference, never narrower than the fixed EQ width.
    static let minimumPlaylistWidth: CGFloat = compositionWidth
    static let defaultPlaylistWidth: CGFloat = compositionWidth
    /// Library Module spec: fits the 230 pt facet column, a 420 pt table and the 260 pt MIXES WELL sidebar.
    static let minimumLibrarySize = CGSize(width: 910, height: 420)
    static let defaultLibrarySize = CGSize(width: 1000, height: 500)

    /// Midnight Hardware key tiers: 36 pt main transport row, 28 pt toggles and actions, 20 pt header,
    /// mini transport and scroll keys. Every key shares a 2 pt radius and 12 pt medium labels.
    static let primaryButtonSize = CGSize(width: 44, height: 36)
    static let secondaryButtonSize = CGSize(width: 64, height: 28)
    static let utilityButtonSize = CGSize(width: 20, height: 20)
    static let keyLabelFontSize: CGFloat = 12
    /// Button-local lamp shared by every toggle; labels start at `keyLampLabelX`.
    static let keyLampSize = CGSize(width: 8, height: 8)
    static let keyLampX: CGFloat = 7
    static let keyLampLabelX: CGFloat = 21

    // MARK: - Module chrome (module coordinates, V2 records 2–12)

    /// Recessed content frame: `content.frame` (7, 27.5, 476, 189.5) within the 490 × 223.5 Player.
    static let contentFrameInsets = (top: CGFloat(27.5), left: CGFloat(7), bottom: CGFloat(6.5), right: CGFloat(7))
    static let headerBrandGlyph = CGRect(x: 9.5, y: 7, width: 18, height: 16)
    static let headerRuleMinX: CGFloat = 37.5
    static let headerRuleMaxX: CGFloat = 405
    /// Gap between the right rule and the leftmost header button (412 − 405 on the Player).
    static let headerRuleGapBeforeButtons: CGFloat = 7
    static let headerRuleY: CGFloat = 9.5
    static let headerRuleHeight: CGFloat = 9.5
    static let headerRuleGapBeforeTitle: CGFloat = 19.5
    static let headerRuleGapAfterTitle: CGFloat = 16.5
    static let headerTitleCenterX: CGFloat = 245
    static let headerBrandInkTop: CGFloat = 8.2
    static let headerMinimizeButton = CGRect(x: 412, y: 5, width: 20, height: 20)
    static let headerCollapseButton = CGRect(x: 438, y: 5, width: 20, height: 20)
    static let headerCloseButton = CGRect(x: 464, y: 5, width: 20, height: 20)
    /// Glyph ink boxes relative to their header button.
    static let headerMinimizeGlyph = CGRect(x: 5.25, y: 11, width: 8.75, height: 2.75)
    static let headerCollapseGlyph = CGRect(x: 4.75, y: 4.5, width: 10.5, height: 10.5)
    static let headerCloseGlyph = CGRect(x: 5, y: 5, width: 10, height: 10)

    // MARK: - Player (content coordinates, scale 1.0)

    static let metadataDigitStyle: MetadataDigitStyle = .mono

    static let playerDisplayWell = CGRect(x: 17, y: 9, width: 168.0, height: 96.0)
    static let playerDisplayInterior = CGRect(x: 19, y: 11.5, width: 164.0, height: 91.5)
    static let playerTrackWell = CGRect(x: 191, y: 9, width: 282, height: 31.5)
    static let playerTrackTextInk = CGRect(x: 196.5, y: 19.25, width: 214.5, height: 14.0)
    static let playerTimer = CGRect(x: 87.5, y: 17, width: 82.0, height: 25.5)
    static let playerPlayGlyph = CGRect(x: 38, y: 20, width: 14.0, height: 18.0)
    static let playerSpectrum = CGRect(x: 36, y: 56, width: 137.5, height: 41.0)
    static let playerChannelLabelL = CGRect(x: 22, y: 60.25, width: 9.0, height: 13.5)
    static let playerChannelLabelR = CGRect(x: 22, y: 79.25, width: 9.0, height: 13.5)

    static let playerBitrateWell = CGRect(x: 191, y: 47.5, width: 40, height: 24)
    static let playerBitrateInk = CGRect(x: 196.5, y: 53.5, width: 25.5, height: 12.5)
    static let playerKbpsInk = CGRect(x: 235, y: 55, width: 26.5, height: 13.5)
    static let playerSampleRateWell = CGRect(x: 269, y: 47.5, width: 34, height: 24)
    static let playerSampleRateInk = CGRect(x: 277, y: 53.5, width: 16.5, height: 12.5)
    static let playerKHzInk = CGRect(x: 307.5, y: 55, width: 20.5, height: 11.5)
    static let playerAutomixKey = CGRect(x: 333, y: 49, width: 50, height: 21)
    static let playerMonoInk = CGRect(x: 387.5, y: 57, width: 30.0, height: 9.0)
    static let playerStereoInk = CGRect(x: 427.5, y: 55, width: 41.0, height: 11.0)

    /// Slider frames enclose the visible track and thumb; hit areas expand from these.
    static let playerVolume = CGRect(x: 207, y: 79, width: 64, height: 24)
    static let playerBalance = CGRect(x: 277, y: 79, width: 44, height: 24)
    static let playerSliderTrackHeight: CGFloat = 12
    static let playerSliderThumbSize = CGSize(width: 20, height: 20)
    /// Handles sit centered on their tracks.
    static let playerSliderThumbOffset: CGFloat = 0
    static let playerPosition = CGRect(x: 17, y: 112.5, width: 456, height: 24)
    static let playerPositionTrackSize = CGSize(width: playerPosition.width, height: 12)
    static let playerPositionThumbSize = CGSize(width: 44, height: 20)
    static let playerPositionThumbOffset: CGFloat = 0

    static let playerEQToggle = CGRect(x: 327, y: 77, width: 43, height: 28)
    static let playerPLToggle = CGRect(x: 374, y: 77, width: 43, height: 28)
    static let playerLIBToggle = CGRect(x: 421, y: 77, width: 52, height: 28)
    /// Button-local indicator lamps and label ink (left edge, baseline).
    static let playerToggleIndicator = CGRect(x: 7, y: 10, width: 8, height: 8)
    static let playerToggleLabelInk = CGPoint(x: 20, y: 18.5)
    static let playerShuffleIndicator = CGRect(x: 8.5, y: 14, width: 8, height: 8)
    static let playerShuffleLabelInk = CGPoint(x: 22.5, y: 22.5)

    static let playerTransport: [CGRect] = [
        CGRect(x: 17, y: 142.5, width: 44, height: 36),
        CGRect(x: 65, y: 142.5, width: 44, height: 36),
        CGRect(x: 113, y: 142.5, width: 44, height: 36),
        CGRect(x: 161, y: 142.5, width: 44, height: 36),
        CGRect(x: 209, y: 142.5, width: 44, height: 36),
        CGRect(x: 257, y: 142.5, width: 44, height: 36),
        CGRect(x: 305, y: 142.5, width: 80, height: 36),
        CGRect(x: 389, y: 142.5, width: 36, height: 36),
        CGRect(x: 429, y: 142.5, width: 44, height: 36),
    ]

    /// Transport glyph boxes (content coordinates): a shared 16 pt cell centered in each key;
    /// Shuffle uses indicator + label instead.
    static let playerTransportGlyphs: [CGRect?] = playerTransport.enumerated().map { index, frame in
        index == 6 ? nil : CGRect(x: frame.midX - 8, y: frame.midY - 8, width: 16, height: 16)
    }

    /// Spectrum: 16 columns × 6 segments sampled from the reference display.
    static let spectrumColumnCount = 16
    static let spectrumSegmentCount = 6
    static let spectrumColumnWidth: CGFloat = 5.5
    static let spectrumColumnPitch: CGFloat = 8.75
    static let spectrumSegmentHeight: CGFloat = 5.0
    static let spectrumSegmentPitch: CGFloat = 6.9

    // MARK: - Equalizer (content coordinates, ReferenceMeasurementsV2 eq-measurements-v2)

    // MARK: - Automix (content coordinates; the mockup's are the window's, a header higher)

    static let automixKeyFontSize: CGFloat = 11
    static let automixWaveforms = CGRect(x: 18, y: 67 - headerHeight, width: 454, height: 122)
    static let automixStatus = CGRect(x: 18, y: 195 - headerHeight, width: 454, height: 46)
    static let automixOnKey = automixKey(x: 18, width: 50)
    static let automixBlendKeys = [76, 104, 132].map { automixKey(x: $0, width: 28) }
    static let automixBassSwapKey = automixKey(x: 204, width: 76)
    static let automixCrossfadeKey = automixKey(x: 280, width: 76)
    static let automixAutoAddKey = automixKey(x: 374, width: 98)
    static let automixMixNowKey = automixKey(x: 374, y: 195, width: 98)

    private static func automixKey(x: CGFloat, y: CGFloat = 36, width: CGFloat) -> CGRect {
        CGRect(x: x, y: y - self.headerHeight, width: width, height: 25)
    }

    // MARK: - Rekordbox (content coordinates; the mockup's are the window's, a header higher)

    static let rekordboxFollowKey = CGRect(x: 20, y: 38 - headerHeight, width: 78, height: 24)
    static let rekordboxLightsKey = CGRect(x: 102, y: 38 - headerHeight, width: 78, height: 24)
    static let rekordboxInput = CGPoint(x: 469, y: 54 - headerHeight)
    static let rekordboxTrack = CGRect(x: 20, y: 70 - headerHeight, width: 450, height: 119)
    static let rekordboxStatus = CGRect(x: 20, y: 198 - headerHeight, width: 450, height: 45)

    // MARK: - Equalizer keys

    static let eqOnToggle = CGRect(x: 17, y: 9, width: 56, height: 28)
    static let eqAutoToggle = CGRect(x: 77, y: 9, width: 72, height: 28)
    static let eqPresetsButton = CGRect(x: 381, y: 9, width: 92, height: 28)
    static let eqOnIndicator = CGRect(x: 14.5, y: 10, width: 8, height: 8)
    static let eqAutoIndicator = CGRect(x: 15, y: 10, width: 8, height: 8)
    static let eqOnLabelInk = CGPoint(x: 28.5, y: 18.5)
    static let eqAutoLabelInk = CGPoint(x: 29, y: 18.5)
    static let eqPresetsLabelInk = CGPoint(x: 13.5, y: 18.5)
    static let eqPresetsTriangle = CGRect(x: 72.5, y: 11, width: 8, height: 6)

    static let eqCurveWell = CGRect(x: 157, y: 6, width: 216, height: 38)
    static let eqCurveFrame = eqCurveWell.insetBy(dx: 7.5, dy: 3)
    static let eqCurveFirstBandOffset: CGFloat = 20
    static let eqCurveBandPitch: CGFloat = 18.39

    static let eqPreampCenterX: CGFloat = 39.5
    static let eqBandCenterX: [CGFloat] = [143, 177, 211, 245, 279, 313, 347, 381, 415, 449]
    static let eqSliderSlotSize = CGSize(width: 12, height: 110)
    static let eqSliderSlotCenterY: CGFloat = 107
    static let eqSliderThumbSize = CGSize(width: 20, height: 20)
    /// Thumb-center travel: +12 dB at the 58 pt tick row, −12 dB at 156 pt.
    static let eqSliderTravel: CGFloat = 98
    static let eqTickWidth: CGFloat = 6.5
    static let eqPreampTickOffset: CGFloat = 15.75
    static let eqOuterBandTickOffset: CGFloat = 17.25
    static let eqDecibelLabelCenterX: CGFloat = 83.5
    static let eqDecibelLabelBaselines: [CGFloat] = [62.5, 111.5, 160.5]
    static let eqBandLabelBaseline: CGFloat = 179.5

    // MARK: - Playlist (content coordinates, playlist-measurements-v2)

    /// Black row area inside the rows well; its height is the default viewport (reference: 196 pt).
    static let playlistRows = CGRect(x: 18.5, y: 10, width: 431, height: 196)
    /// Well lip around the row area: left, top, right, bottom.
    static let playlistRowsWellOutsets = (left: CGFloat(2), top: CGFloat(1.5), right: CGFloat(2.5), bottom: CGFloat(2))
    /// Scrollbar x/width; it spans the rows well lip, from 1.5 pt above the row area to 2 pt below it.
    static let playlistScrollbar = CGRect(x: 453, y: 8.5, width: 20, height: 199.5)
    static let playlistScrollbarUpButtonHeight: CGFloat = 20
    static let playlistScrollbarDownButtonHeight: CGFloat = 20
    static let playlistScrollbarThumbLength: CGFloat = 36
    static let playlistScrollbarThumbInset: CGFloat = 2
    static let playlistScrollbarUpGlyph = CGRect(x: 6, y: 6, width: 8, height: 8)
    static let playlistScrollbarDownGlyph = CGRect(x: 6, y: 6, width: 8, height: 8)
    /// Footer frame starts this far below the row area and follows the viewport.
    static let playlistFooterGap: CGFloat = 2
    static let playlistFooterHeight: CGFloat = 68.5
    /// Resize strip along the Playlist content's bottom edge, below every footer control.
    static let playlistResizeStripHeight: CGFloat = 6
    /// Resize grip offset from the Playlist content's bottom-right corner, clear of LIST OPTS.
    static let playlistResizeGrip = CGRect(x: -30, y: -25, width: 14, height: 14)
    static let playlistDurationColumnWidth: CGFloat = 42
    /// Row text in row coordinates: number advance ends at 27, titles start at 38, durations end 12.75 pt
    /// before the row's trailing edge.
    static let playlistRowNumberMaxX: CGFloat = 27
    static let playlistRowTitleX: CGFloat = 42
    static let playlistDurationTrailingInset: CGFloat = 12.75
    static let playlistRowFontSize: CGFloat = 13.75

    /// Footer-local frames (footer origin at the row area's left content edge x = 0).
    static let playlistFooterButtons: [(label: String, rect: CGRect)] = [
        ("ADD", CGRect(x: 17, y: 4, width: 44, height: 28)),
        ("REM", CGRect(x: 65, y: 4, width: 44, height: 28)),
        ("SEL", CGRect(x: 113, y: 4, width: 44, height: 28)),
        ("MISC", CGRect(x: 161, y: 4, width: 44, height: 28)),
        ("LIST OPTS", CGRect(x: 391, y: 4, width: 82, height: 28)),
    ]
    static let playlistFooterSummaryWell = CGRect(x: 209, y: 4, width: 178, height: 28)
    static let playlistFooterCounterWell = CGRect(x: 17, y: 36, width: 188, height: 20)
    static let playlistFooterRemainingWell = CGRect(x: 349, y: 36, width: 107, height: 20)
    static let playlistFooterReadoutFontSize: CGFloat = 12
    static let playlistFooterTransport: [(frame: CGRect, glyph: CGRect)] = (0 ..< 5).map { index in
        (CGRect(x: 209 + index * 28, y: 36, width: 24, height: 20), CGRect(x: 7, y: 5, width: 10, height: 10))
    }

    enum MetadataDigitStyle: String {
        case mono
        case segments
    }
}
