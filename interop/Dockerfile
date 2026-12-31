FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends thunderbird xvfb xauth unzip python3 && rm -rf /var/lib/apt/lists/*
RUN thunderbird --version && unzip -l /usr/lib/thunderbird/omni.ja | grep -i caldav | head -40
RUN printf '%s\n' 'pref("general.config.filename", "qualendar.cfg");' 'pref("general.config.obscure_value", 0);' 'pref("general.config.sandbox_enabled", false);' 'pref("browser.dom.window.dump.enabled", true);' > /usr/lib/thunderbird/defaults/pref/qualendar.js
COPY test.cfg /usr/lib/thunderbird/qualendar.cfg
COPY peer.py /peer.py
COPY run.sh /run.sh
USER 65532
ENV HOME=/tmp
CMD ["sh","/run.sh"]
