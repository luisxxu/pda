#!/bin/bash -l
#SBATCH --job-name=mmcdownload
#SBATCH --output=/home/lxxu/logs/%x-%j.out
#SBATCH --error=/home/lxxu/logs/%x-%j.err
#SBATCH --mail-type=ALL
#SBATCH --mail-user=lxxu@ucsd.edu
#SBATCH --time=10:00:00
#SBATCH --mem-per-cpu=4G
#SBATCH --cpus-per-task=8

# read header line into array
IFS=$'\t' read -r -a headers < mmc.tsv   

# get the raw line with header and study metadata from the slurm array task id
header_line=$(sed -n "1p" "mmc.tsv" | tr -d '\n')
data_line=$(sed -n "${SLURM_ARRAY_TASK_ID}p" "mmc.tsv")

# read metadata line into array
IFS=$'\t' read -r -a values <<< "$data_line"

# export metadata as variables
for i in "${!headers[@]}"; do
  # clean variable name
  varname=$(echo "${headers[$i]}" | tr -d '[:punct:]' | tr ' ' '_' | sed 's/^_//;s/_$//')

  # assign metadata value to variable
  declare "$varname=${values[$i]}"
done

accession=$(echo "$accession" | tr -d '[:space:]')

echo "Processing study: $study with accession: $accession"

# generate study's directory
if [ -d $study ] && [ -d "$study/$accession" ] && [ ! -s "$study/$accession/missing_files.txt"]; then
    echo "Study directory $study/$accession already exists. Skipping download step."
    cd $study
elif [ -d $study ] && [ -d "$study/$accession" ] && [ -s "$study/$accession/missing_files.txt" ]; then
    cd $study
    echo "Study directory $study/$accession already exists but has missing files. Retrying downloads."
    grep -o '"fastq_ftp":"[^"]*"' "${accession}/${accession}.json" | sed 's/"fastq_ftp":"//' | tr ';' '\n' | sed 's/"$//' > "${accession}/urls.txt"

    URL_FILE="${accession}/urls.txt"
    DOWNLOAD_DIR="${accession}"
    MISSING_NAMES="${accession}/missing_files.txt"
    MISSING_URLS="${accession}/missing_urls.txt"
    FINAL_NAMES="${accession}/final_missing_files.txt"

    retries=0

    # Loop until there are no missing files
    while true; do
        echo "Checking for missing files..."

        # Extract expected filenames
        basename -a $(cat "$URL_FILE") | sort > "${accession}/expected_files.txt"

        # Get downloaded filenames
        ls "$DOWNLOAD_DIR" | sort > "${accession}/downloaded_files.txt"

        # Find missing files by comparing expected vs downloaded
        comm -23 "${accession}/expected_files.txt" "${accession}/downloaded_files.txt" > "$MISSING_NAMES"

        # If no missing files, exit loop
        if [[ ! -s "$MISSING_NAMES" ]]; then
            echo "All files downloaded."
            break
        fi

        if (( retries >= 20 )); then
            echo "Maximum retries reached. Exiting."
            echo "Missing files: $(cat "$MISSING_NAMES")"
            break
        fi

        # Extract missing file URLs
        grep -Ff "$MISSING_NAMES" "$URL_FILE" > "$MISSING_URLS"

        echo "Retrying download of missing files..."
        count=0
        while read -r url; do
            wget --tries=5 --waitretry=5 -c "ftp://$url" -P "$DOWNLOAD_DIR" &
            ((count++))
            if ((count % 8 == 0)); then
                wait
            fi
        done < "$MISSING_URLS"

        wait  # Ensure all background downloads finish before next loop
        retries=$((retries + 1))
    done
else
    echo "No previous study directory found. Creating new directory."

    mkdir "$study"
    cd "$study"
    mkdir "$accession"

    # download fastq files from study json using ftp links
    count=0
    {
        curl -s "https://www.ebi.ac.uk/ena/portal/api/filereport?accession=${accession}&result=read_run&fields=study_accession,sample_accession,experiment_accession,run_accession,tax_id,scientific_name,fastq_ftp,submitted_ftp,sra_ftp,bam_ftp&format=json&download=true&limit=0" >  "${accession}/${accession}.json"
        grep -o '"fastq_ftp":"[^"]*"' "${accession}/${accession}.json" | \
        sed 's/"fastq_ftp":"//' | \
        tr ';' '\n' | \
        sed 's/"$//' | \
        while read -r url; do
            if [ -n "$url" ]; then
                wget --tries=5 --waitretry=5 -c "ftp://$url" -P "${accession}" &
                ((count++))
                if ((count % 8 == 0)); then
                    wait
                fi
            fi
        done
        wait
    } > /dev/null 2>&1

    echo "Initial downloads complete. Retrying downloads on missing files now."

    grep -o '"fastq_ftp":"[^"]*"' "${accession}/${accession}.json" | sed 's/"fastq_ftp":"//' | tr ';' '\n' | sed 's/"$//' > "${accession}/urls.txt"

    URL_FILE="${accession}/urls.txt"
    DOWNLOAD_DIR="${accession}"
    MISSING_NAMES="${accession}/missing_files.txt"
    MISSING_URLS="${accession}/missing_urls.txt"
    FINAL_NAMES="${accession}/final_missing_files.txt"

    retries=0

    # Loop until there are no missing files
    while true; do
        echo "Checking for missing files..."

        # Extract expected filenames
        basename -a $(cat "$URL_FILE") | sort > "${accession}/expected_files.txt"

        # Get downloaded filenames
        ls "$DOWNLOAD_DIR" | sort > "${accession}/downloaded_files.txt"

        # Find missing files by comparing expected vs downloaded
        comm -23 "${accession}/expected_files.txt" "${accession}/downloaded_files.txt" > "$MISSING_NAMES"

        # If no missing files, exit loop
        if [[ ! -s "$MISSING_NAMES" ]]; then
            echo "All files downloaded."
            break
        fi

        if (( retries >= 10 )); then
            echo "Maximum retries reached. Exiting."
            echo "Missing files: $(cat "$MISSING_NAMES")"
            break
        fi

        # Extract missing file URLs
        grep -Ff "$MISSING_NAMES" "$URL_FILE" > "$MISSING_URLS"

        echo "Retrying download of missing files..."
        count=0
        while read -r url; do
            wget --tries=5 --waitretry=5 -c "ftp://$url" -P "$DOWNLOAD_DIR" &
            ((count++))
            if ((count % 8 == 0)); then
                wait
            fi
        done < "$MISSING_URLS"

        wait  # Ensure all background downloads finish before next loop
        retries=$((retries + 1))
    done
fi

echo "Download step complete."