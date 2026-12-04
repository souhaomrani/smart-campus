# Image du rejeu : génère le jeu de données puis le publie sur le broker (TLS + authentification).
FROM python:3.12.8-slim
RUN pip install --no-cache-dir paho-mqtt==2.1.0
WORKDIR /app
COPY generer_donnees.py rejeu.py lancer.sh ./
RUN chmod +x lancer.sh
ENTRYPOINT ["./lancer.sh"]
