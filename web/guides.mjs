// Shared by the static documentation and the one-time credential dialogs.
export const devices = [
    [
        'ios',
        'Apple Calendar on iPhone or iPad',
        [
            'Open Settings → Apps → Calendar → Calendar Accounts. On older devices, open Settings → Calendar → Accounts.',
            'Tap Add Account → Other → Add CalDAV Account.',
            'Enter the Qualendar server address, username and device password. Give the account a name.',
            'Tap Next, then Save. Open Calendar → Calendars and select the calendars you want to see.',
        ],
    ],
    [
        'mac',
        'Apple Calendar on Mac',
        [
            'Open Calendar → Add Account. Choose Other CalDAV Account and click Continue.',
            'Choose Manual. Enter your Qualendar username, device password and server address.',
            'Click Sign In. Choose View → Show Calendar List and check the calendars you want to see.',
        ],
    ],
    [
        'davx5',
        'DAVx⁵ on Android',
        [
            'Install DAVx⁵ from Google Play or F-Droid. Allow calendar access when prompted.',
            'Tap + and choose Login with URL and user name.',
            'Paste the server address into Base URL. Enter your username and device password, then tap Login and create the account.',
            'Open the CalDAV tab, select your calendars and sync. Enable those calendars in your Android calendar app.',
        ],
    ],
    [
        'thunderbird',
        'Thunderbird',
        [
            'Open the Calendar tab. Right-click the calendar list and choose New Calendar → On the Network.',
            'Enter your Qualendar username and paste the server address into Location. Click Find Calendars.',
            'Enter the device password when prompted. Select the calendars you want and click Subscribe.',
        ],
    ],
    [
        'fantastical',
        'Fantastical',
        [
            'Open Fantastical → Settings → Accounts → Add Account. Choose CalDAV.',
            'Enter the server address, username and device password. Save the account.',
            'Open the calendar list and enable your Qualendar calendars in the calendar set you use.',
        ],
    ],
    [
        'fastmail',
        'Fastmail',
        [
            'In Fastmail, add a calendar account and choose Other CalDAV.',
            'Paste the CalDAV username shown here into Email, then enter the device password and Server URL.',
        ],
    ],
    [
        'other',
        'Other CalDAV app',
        [
            'Add a calendar account and choose CalDAV.',
            'Enter the server address, username and device password. Save the account, choose your calendars and refresh.',
        ],
    ],
];
export const subscriptions = [
    [
        'google',
        'Google Calendar',
        [
            'Open Google Calendar in a desktop browser. Next to Other calendars, click + and choose From URL.',
            'Paste the subscription link and click Add calendar. Look under Other calendars for your new calendar.',
        ],
    ],
    [
        'outlook',
        'Outlook',
        [
            'Open Calendar in Outlook on the web. Choose Add calendar → Subscribe from web.',
            'Paste the subscription link, name the calendar and click Import.',
        ],
    ],
    [
        'subscribe',
        'Other calendar app',
        [
            'Choose Add calendar → From URL or Subscribe by URL.',
            'Paste the subscription link, give the calendar a name and save. Choose Subscribe if the app offers a one-time import instead.',
        ],
    ],
];
export const profileSteps = {
    ios: 'Open Settings → Profile Downloaded. Tap Install and enter your passcode.',
    mac: 'Open System Settings → General → Device Management or Privacy & Security → Profiles. Double-click the Qualendar profile and choose Install.',
};
export const feedNote =
    'Anyone with the link can read the calendar. Google and Outlook need to reach the link from the internet, so a private NAS address won’t work. Updates can take several hours.';
