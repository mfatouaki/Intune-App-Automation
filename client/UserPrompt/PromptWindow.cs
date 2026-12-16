using System;
using System.IO;
using System.Reflection;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;

namespace IntuneAppAutomation.UserPrompt
{
    internal sealed class PromptWindow
    {
        private readonly IChannel channel;
        private readonly Window window;
        private readonly DispatcherTimer timer;
        private readonly TextBlock name, version, organization, heading, explanation, status, policyText, countdown;
        private readonly ItemsControl processes;
        private readonly Border processCard;
        private readonly Button next, later, dismiss;
        private readonly UniformGrid actions;
        private readonly Image logo;
        private readonly ProgressBar remaining;
        private Snapshot snapshot;
        private bool busy, internalClose, deferRequested;
        private volatile bool closed;
        internal int Result { get; private set; }

        internal PromptWindow(IChannel channel,Snapshot initial)
        {
            this.channel=channel;
            using(var stream=Assembly.GetExecutingAssembly().GetManifestResourceStream("PromptWindow.xaml")) {
                if(stream == null) throw new InvalidDataException("Missing dialog resource.");
                window=(Window)XamlReader.Load(stream);
            }
            name=(TextBlock)window.FindName("AppName"); version=(TextBlock)window.FindName("AppVersion");
            organization=(TextBlock)window.FindName("Organization"); heading=(TextBlock)window.FindName("Heading");
            explanation=(TextBlock)window.FindName("Explanation"); status=(TextBlock)window.FindName("Status");
            policyText=(TextBlock)window.FindName("PolicyText"); countdown=(TextBlock)window.FindName("Countdown");
            processes=(ItemsControl)window.FindName("Processes"); processCard=(Border)window.FindName("ProcessCard");
            next=(Button)window.FindName("Continue"); later=(Button)window.FindName("Later");
            dismiss=(Button)window.FindName("Dismiss"); actions=(UniformGrid)window.FindName("Actions");
            logo=(Image)window.FindName("Logo"); remaining=(ProgressBar)window.FindName("Remaining");
            snapshot=initial; Result=1618; Apply(snapshot);
            timer=new DispatcherTimer {Interval=TimeSpan.FromSeconds(1)};
            timer.Tick+=delegate { Theme(snapshot.theme); Exchange(snapshot.remainingSeconds <= 0 ? "timeout" : "refresh"); };
            next.Click+=delegate { Exchange(snapshot.canContinue ? "continue" : "closeApps"); };
            later.Click+=delegate { Defer(); };
            dismiss.Click+=delegate { Defer(); };
            window.Closing+=delegate(object sender,System.ComponentModel.CancelEventArgs e) {
                if(internalClose) return;
                e.Cancel=true; Defer();
            };
            window.PreviewKeyDown+=delegate(object sender,KeyEventArgs e) {
                if(e.Key == Key.Escape) { e.Handled=true; Defer(); }
            };
            window.SourceInitialized+=delegate { Theme(snapshot.theme); };
            window.SizeChanged+=delegate { Position(); };
            window.Loaded+=delegate {
                var area=SystemParameters.WorkArea;
                window.MinWidth=Math.Min(340,Math.Max(240,area.Width-32));
                window.Width=Math.Min(480,Math.Max(window.MinWidth,area.Width-32));
                window.MinHeight=Math.Min(320,Math.Max(240,area.Height-32));
                window.MaxHeight=Math.Max(window.MinHeight,Math.Min(720,area.Height-32));
                Position();
                if(snapshot.canDefer) later.Focus(); else window.Focus();
                Exchange("shown"); timer.Start();
            };
            window.Closed+=delegate { closed=true; timer.Stop(); };
        }
        private void Position()
        {
            var area=SystemParameters.WorkArea;
            window.Left=Math.Max(area.Left+16,area.Right-window.ActualWidth-16);
            window.Top=Math.Max(area.Top+16,area.Bottom-window.ActualHeight-16);
        }
        private void Defer()
        {
            if(!snapshot.canDefer && !snapshot.preview) return;
            deferRequested=true;
            if(!busy) Exchange("defer");
        }
        private void Finish(int result)
        { Result=result; internalClose=true; window.Close(); }
        private void Exchange(string action)
        {
            if(busy || closed) return;
            busy=true; next.IsEnabled=false; later.IsEnabled=false; dismiss.IsEnabled=false;
            Task.Run(delegate { return channel.Request(action); }).ContinueWith(delegate(Task<Snapshot> task) {
                if(task.IsFaulted) { var observed=task.Exception; }
                if(closed || window.Dispatcher.HasShutdownStarted) return;
                try { window.Dispatcher.BeginInvoke(new Action(delegate {
                    busy=false;
                    if(closed) return;
                    if(task.IsFaulted || task.IsCanceled) { Finish(1618); return; }
                    snapshot=task.Result;
                    if(snapshot.finished) { Finish(snapshot.resultCode); return; }
                    Apply(snapshot);
                    if(deferRequested) { deferRequested=false; Defer(); }
                })); } catch(InvalidOperationException) { }
            });
        }
        private void Apply(Snapshot s)
        {
            name.Text=s.applicationName; version.Text="Version "+s.version;
            organization.Text=String.IsNullOrWhiteSpace(s.organizationName) ? "Application update" : s.organizationName;
            heading.Text=s.texts["closeTitle"]; explanation.Text=s.texts["closeMessage"];
            processCard.Visibility=s.processNames.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
            processes.ItemsSource=s.processNames;
            policyText.Text=s.texts[s.canDefer ? "deferralMessage" : "enforcedMessage"];
            status.Text=String.IsNullOrEmpty(s.message) ? s.deferralStatus : s.message;
            countdown.Text=s.texts["countdownMessage"];
            remaining.Maximum=s.timeoutSeconds; remaining.Value=s.remainingSeconds;
            next.Content=s.texts["closePrimaryButton"]; next.IsEnabled=!busy && !s.blockedByOtherSession;
            later.Content=s.texts["closeLaterButton"]; later.IsEnabled=!busy && (s.canDefer || s.preview);
            later.Visibility=s.canDefer ? Visibility.Visible : Visibility.Collapsed;
            dismiss.IsEnabled=!busy && (s.canDefer || s.preview);
            dismiss.Visibility=s.canDefer || s.preview ? Visibility.Visible : Visibility.Collapsed;
            actions.Columns=s.canDefer ? 2 : 1;
            later.ToolTip="Postpone this attempt. Intune controls the next retry.";
            next.ToolTip="Close the listed programs and continue. Unsaved work may be lost.";
            if(!String.IsNullOrEmpty(s.logoPath) && logo.Source == null) {
                try {
                    PromptConfiguration.EnsurePlainPath(s.logoPath);
                    using(var stream=File.OpenRead(s.logoPath)) {
                        if(stream.Length > 1048576) throw new InvalidDataException();
                        var image=new BitmapImage();
                        image.BeginInit(); image.CacheOption=BitmapCacheOption.OnLoad; image.StreamSource=stream;
                        image.DecodePixelWidth=740; image.EndInit(); image.Freeze(); logo.Source=image;
                    }
                    logo.Visibility=Visibility.Visible;
                } catch { logo.Visibility=Visibility.Collapsed; }
            }
            Theme(s.theme);
        }
        private void Brush(string name,Color color) { window.Resources[name]=new SolidColorBrush(color); }
        private static Color ColorOf(string text) { return (Color)ColorConverter.ConvertFromString(text); }
        private void Theme(string preference)
        {
            bool dark=preference == "Dark";
            if(preference == "Windows") {
                try {
                    using(var key=Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"))
                        dark=key != null && Convert.ToInt32(key.GetValue("AppsUseLightTheme",1)) == 0;
                } catch { dark=false; }
            }
            if(SystemParameters.HighContrast) {
                Brush("UiBackground",SystemColors.WindowColor); Brush("UiSurface",SystemColors.ControlColor);
                Brush("UiText",SystemColors.WindowTextColor); Brush("UiMuted",SystemColors.WindowTextColor);
                Brush("UiBorder",SystemColors.WindowTextColor); Brush("UiDisabled",SystemColors.ControlColor);
                Brush("UiAccent",SystemColors.HighlightColor); Brush("UiAccentText",SystemColors.HighlightTextColor);
            } else {
                Brush("UiBackground",ColorOf(dark ? "#202020" : "#FAFAFA"));
                Brush("UiSurface",ColorOf(dark ? "#292929" : "#FFFFFF"));
                Brush("UiText",ColorOf(dark ? "#F4F4F4" : "#161616"));
                Brush("UiMuted",ColorOf(dark ? "#BBBBBB" : "#595959"));
                Brush("UiBorder",ColorOf(dark ? "#494949" : "#D5D5D5"));
                Brush("UiDisabled",ColorOf(dark ? "#343434" : "#EAEAEA"));
                Color accent=ColorOf(dark ? "#60A5FA" : "#0067C0");
                try {
                    using(var key=Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\DWM")) {
                        if(key != null) {
                            uint argb=unchecked((uint)Convert.ToInt32(key.GetValue("ColorizationColor",unchecked((int)0xFF0067C0))));
                            accent=Color.FromRgb((byte)(argb >> 16),(byte)(argb >> 8),(byte)argb);
                        }
                    }
                } catch { }
                Brush("UiAccent",accent);
                double luminance=0.2126*Linear(accent.R)+0.7152*Linear(accent.G)+0.0722*Linear(accent.B);
                Brush("UiAccentText",luminance > 0.179 ? Colors.Black : Colors.White);
            }
            Native.WindowAppearance(new WindowInteropHelper(window).Handle,dark);
        }
        private static double Linear(byte channel) { double c=channel/255.0; return c <= 0.04045 ? c/12.92 : Math.Pow((c+0.055)/1.055,2.4); }
        internal Window View { get { return window; } }
    }
}

