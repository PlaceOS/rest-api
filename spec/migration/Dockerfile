FROM placeos/crystal:latest

WORKDIR /app

COPY . /app

# Keep migrations aligned with the released runtime dependency.
ARG PLACE_MODELS_COMMIT=09ca8ba18ea19e6dc55ce313838358297d493d4b
RUN git clone --depth 1 --branch v9.127.0 https://github.com/PlaceOS/models \
    && git -C models checkout --detach "$PLACE_MODELS_COMMIT"
RUN mv ./models/migration/db ./db

ENV PATH /app/bin:$PATH

RUN shards build

ENTRYPOINT [ "/app/run.sh" ]
