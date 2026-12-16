ReelRecipe - build and install from Windows

UPDATING AN EXISTING REPOSITORY
Unzip, open the ReelRecipe folder, select everything inside it, and drag it into your
repository's Add file > Upload files page. Same-named files are replaced. Commit, wait for
the green check, then download and reinstall the new ReelRecipe.ipa (step B).

SHARING INTO THE APP
In TikTok, Instagram or YouTube tap Share, then ReelRecipe. If it isn't in the row of apps,
scroll to the end and tap More. If it only copies the link, open ReelRecipe and tap Paste.

CHECK FIRST
Recipe extraction needs an iPhone 15 Pro or newer (not the plain iPhone 15),
iOS 26 or later, and Apple Intelligence turned on.

A. BUILD (on github.com)
1. Unzip this file on your PC.
2. Make a free GitHub account and create a new repository.
   Public = builds are free, but anyone can see the code.
   Private = uses your free monthly allowance.
3. Choose "uploading an existing file". Open the ReelRecipe folder, select
   EVERYTHING inside it (including .github), drag it in, and commit.
4. Open the Actions tab. Wait for "Build iPhone app" to finish with a green check.
   If there is no such workflow: Add file > Create new file, name it
   .github/workflows/build.yml, paste the contents of that file, and commit.
5. Click the finished run, download ReelRecipe-ipa, and unzip it.

B. INSTALL (on your PC)
1. Get Sideloadly from https://sideloadly.io and follow its Windows requirements.
2. Plug in your iPhone and tap Trust.
3. Drag ReelRecipe.ipa into Sideloadly, enter your Apple ID, press Start.
   This gives a third-party tool your Apple login. A separate spare Apple ID is safer.
4. On the iPhone: Settings > Privacy & Security > Developer Mode > On.
   If asked, also trust your Apple ID under Settings > General > VPN & Device Management.

With a free Apple ID the app stops opening after 7 days. Run step B3 again
with the same Apple ID. Don't delete the app first, so your recipes stay.

IF THE BUILD FAILS
Open the failed run, click the red step, and paste the error lines into the chat.
