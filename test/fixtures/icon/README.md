A made-up app with nothing but an icon, for apk_icon_test.dart. `icon.apk` is built from the files here:

    aapt2 compile --dir res -o c.zip
    aapt2 link -o icon.apk -I android.jar --manifest AndroidManifest.xml c.zip
